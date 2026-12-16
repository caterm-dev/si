//! Typed symbols join lexical spans without contributing a word or a gram.
use std::sync::Arc;

use super::{
    Candidate, CandidateLanguage, EdgeDetails, Frontier, History, Lane, Language, MAX_OUTPUT_BYTES,
    Path, Scores, Search, Trace,
};
use crate::conversion::scoring::verbatim_score;

// Dictionary surfaces can already contain symbols missing from their keys
// (e.g. "C++" under "c"). Never introduce an extra copy at a join.
pub(super) fn symbols_were_typed(source: &str, output: &str) -> bool {
    let mut typed = source.bytes().filter(u8::is_ascii_punctuation);
    // Pinyin separators and u: may have been consumed on a mixed path.
    for mark in output.bytes().filter(u8::is_ascii_punctuation) {
        if !typed.any(|byte| byte == mark) {
            return false;
        }
    }
    true
}

impl Search<'_, '_, '_, '_> {
    pub(super) fn connect(&mut self, start: usize, frontier: &Frontier, symbol: &str) {
        let end = start + 1;
        if end < self.reuse_before {
            return;
        }
        let details = Arc::new(EdgeDetails {
            cuts: vec![self.input.source_end(end)],
            aligned: false,
            confirmation: None,
            correction_kind: None,
        });
        for (_, beam) in frontier.beams() {
            for path in &beam.paths {
                if path.corrected
                    || path.output.len() + symbol.len() > MAX_OUTPUT_BYTES
                    || (!path.connected
                        && !path.personal
                        && path.mask & Language::English.mask() != 0
                        && !symbols_were_typed(self.input.source_span(0, start), &path.output))
                {
                    continue;
                }
                let mut output = String::with_capacity(path.output.len() + symbol.len());
                output.push_str(&path.output);
                output.push_str(symbol);
                let next = Path {
                    output,
                    trace: Arc::new(Trace {
                        previous: Some(Arc::clone(&path.trace)),
                        details: Arc::clone(&details),
                        output_start: path.output.len(),
                        space: false,
                    }),
                    units: end,
                    history: History::default(),
                    context_adjustment: Scores::default(),
                    token_sum: 0.0,
                    adjustment: 0.0,
                    search_adjustment: 0.0,
                    english_end: 0,
                    splits_english: false,
                    constructed: true,
                    connected: true,
                    ..*path
                };
                self.lattice[end]
                    .beam(Lane::Personalized, path.mask, true)
                    .insert(
                        next,
                        Lane::Personalized,
                        end == self.limit,
                        if end == self.limit {
                            self.terminal_width
                        } else {
                            self.beam_width
                        },
                    );
            }
        }
    }

    pub(super) fn offer_identifier(&mut self) {
        let Some(parts) = self.input.identifier_parts() else {
            return;
        };
        let source = self.input.source_span(0, self.limit);
        // A code or address is one opaque span. Charge per component, not per
        // symbol, so repeated operators do not create alternative tokenizations.
        let score = verbatim_score(parts);
        self.results.insert(
            Candidate {
                text: source.to_owned(),
                language: CandidateLanguage::English,
                consumed_bytes: source.len(),
                score_bits: Some(score),
                context_adjustment: 0.0,
                reranking_bonus: 0.0,
                completion: false,
                lexical_tokens: 0,
                word_ends: Vec::new(),
                source_boundaries: vec![source.len()],
                confirmation_boundaries: Vec::new(),
                personal: false,
                preferred: false,
                verbatim: true,
                correction: None,
                token_bonus: 0.0,
            },
            score,
        );
    }
}
