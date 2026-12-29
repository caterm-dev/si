//! Opt-in grouped-key decoder. Standard keyboard conversion is unchanged.
use std::collections::HashSet;

use super::scoring::{History, WordScore};
use super::{CandidateEngine, CandidateLanguage, ConversionWork, EnabledLanguages, Language};

const MAX_KEYS: usize = 64;
const BEAM: usize = 64;
const MAX_RESULTS: usize = 32;

#[derive(Clone, Debug, PartialEq)]
pub struct GroupedCandidate {
    pub text: String,
    /// One actual dictionary spelling per pressed key; never a guessed source literal.
    pub spelling: String,
    pub language: CandidateLanguage,
    pub score_bits: f64,
    pub consumed_keys: usize,
    pub lexical_tokens: usize,
}

#[derive(Clone, Default)]
struct Path {
    text: String,
    spelling: String,
    history: History,
    languages: u8,
    score: f64,
    tokens: usize,
}

impl CandidateEngine<'_> {
    /// Each bit 0..25 permits a..z at one key position. Invalid or over-limit
    /// requests yield no results. Exact lexical paths only: no correction,
    /// completion, initials, personal learning, host context or neural ranking.
    pub fn grouped_candidates(
        &self,
        keys: &[u32],
        languages: EnabledLanguages,
        work: Option<&ConversionWork>,
    ) -> Vec<GroupedCandidate> {
        self.grouped_candidates_with_case(keys, 0, false, languages, work)
    }

    /// Capitalization bits refer to source key positions. Prefixes consume only
    /// their own spelling; pending keys never contribute to their score.
    pub fn grouped_candidates_with_case(
        &self,
        keys: &[u32],
        uppercase: u64,
        prefixes: bool,
        languages: EnabledLanguages,
        work: Option<&ConversionWork>,
    ) -> Vec<GroupedCandidate> {
        if keys.is_empty()
            || keys.len() > MAX_KEYS
            || keys.iter().any(|&mask| mask == 0 || mask >> 26 != 0)
        {
            return Vec::new();
        }
        let mut columns = vec![Vec::<Path>::new(); keys.len() + 1];
        columns[0].push(Path::default());
        let mut scoring = self.scoring.session(Default::default());
        let mut prefix_results = Vec::new();
        for start in 0..keys.len() {
            if work.is_some_and(ConversionWork::is_cancelled) {
                return Vec::new();
            }
            let mut paths = std::mem::take(&mut columns[start]);
            trim(&mut paths);
            if prefixes && start > 0 {
                prefix_results.extend(results(paths.iter().take(8).cloned(), start));
            }
            if paths.is_empty() {
                continue;
            }
            for language in Language::ALL {
                if !(if language == Language::Chinese {
                    languages.chinese
                } else {
                    languages.english
                }) {
                    continue;
                }
                self.lookup
                    .visit_grouped(language, &keys[start..], work, |word, spelling| {
                        let end = start + spelling.len();
                        let word_score = WordScore::new(word);
                        for path in &paths {
                            let (history, score) = if start == 0 {
                                let (history, score, adjustment) =
                                    scoring.start(word, 0, end, false);
                                (history, score.base + adjustment.base)
                            } else {
                                let (history, score) =
                                    scoring.step(path.history, &word_score, 0, end, false);
                                (history, score.base)
                            };
                            let mut text = path.text.clone();
                            if language == Language::English && !text.is_empty() {
                                text.push(' ');
                            } else if path.history.last() == Some(Language::English) {
                                text.push(' ');
                            }
                            if language == Language::English {
                                let mut position = start;
                                for character in word.text.chars() {
                                    let capital = character.is_ascii_alphabetic()
                                        && position < end
                                        && uppercase & (1 << position) != 0;
                                    text.push(if capital {
                                        character.to_ascii_uppercase()
                                    } else {
                                        character
                                    });
                                    if character.is_ascii_alphabetic() {
                                        position += 1;
                                    }
                                }
                            } else {
                                text.push_str(word.text);
                            }
                            if text.len() > super::MAX_OUTPUT_BYTES {
                                continue;
                            }
                            let mut source = path.spelling.clone();
                            for (offset, letter) in spelling.bytes().enumerate() {
                                source.push(char::from(
                                    if uppercase & (1 << (start + offset)) != 0 {
                                        letter.to_ascii_uppercase()
                                    } else {
                                        letter
                                    },
                                ));
                            }
                            columns[end].push(Path {
                                text,
                                spelling: source,
                                history,
                                languages: path.languages
                                    | if language == Language::Chinese { 1 } else { 2 },
                                score: path.score + score,
                                tokens: path.tokens + 1,
                            });
                        }
                        if columns[end].len() >= BEAM * 4 {
                            trim(&mut columns[end]);
                        }
                    });
            }
        }
        if work.is_some_and(ConversionWork::is_cancelled) {
            return Vec::new();
        }
        let mut paths = std::mem::take(&mut columns[keys.len()]);
        trim(&mut paths);
        let mut output = results(paths, keys.len());
        if prefixes {
            prefix_results.sort_by(|a, b| {
                b.consumed_keys
                    .cmp(&a.consumed_keys)
                    .then_with(|| b.score_bits.total_cmp(&a.score_bits))
                    .then_with(|| a.text.as_bytes().cmp(b.text.as_bytes()))
                    .then_with(|| a.language.cmp(&b.language))
                    .then_with(|| a.spelling.cmp(&b.spelling))
            });
            output.extend(prefix_results.into_iter().take(24));
        }
        output
    }
}

fn results(paths: impl IntoIterator<Item = Path>, consumed_keys: usize) -> Vec<GroupedCandidate> {
    let mut seen = HashSet::new();
    paths
        .into_iter()
        .filter(|path| seen.insert((path.text.clone(), path.spelling.clone(), path.languages)))
        .take(MAX_RESULTS)
        .map(|path| GroupedCandidate {
            text: path.text,
            spelling: path.spelling,
            language: match path.languages {
                1 => CandidateLanguage::Chinese,
                2 => CandidateLanguage::English,
                _ => CandidateLanguage::Mixed,
            },
            score_bits: path.score,
            consumed_keys,
            lexical_tokens: path.tokens,
        })
        .collect()
}

fn trim(paths: &mut Vec<Path>) {
    paths.sort_by(|a, b| {
        b.score
            .total_cmp(&a.score)
            .then_with(|| a.text.as_bytes().cmp(b.text.as_bytes()))
            .then_with(|| a.languages.cmp(&b.languages))
            .then_with(|| a.spelling.cmp(&b.spelling))
    });
    let mut seen = HashSet::new();
    paths.retain(|path| {
        seen.insert((
            path.text.clone(),
            path.spelling.clone(),
            path.languages,
            path.history,
        ))
    });
    paths.truncate(BEAM);
}
