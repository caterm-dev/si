//! Reuse ordinary source frontiers; rebuild destinations affected by an edit.
//! Correction budgets/floors are request-dependent, so corrected paths are
//! always reconstructed using the current ordinary frontiers and current input.

use super::*;
use crate::conversion::context::FieldContext;
use crate::conversion::scoring::{StartCounts, StartSpan};
use crate::conversion::work::ConversionCache;

// One MiB is reserved for shared lexical facts and opening-column effects.
const MAX_RETAINED_BYTES: usize = 3 * 1024 * 1024;

#[derive(PartialEq)]
struct Settings {
    languages: EnabledLanguages,
    preview: bool,
    correction: Option<CorrectionSensitivity>,
    phrases: Vec<(String, String, CandidateLanguage, bool)>,
    tokens: Vec<(String, String, CandidateLanguage, u64)>,
    paths: Vec<(usize, String, CandidateLanguage, u64, u64)>,
}

pub(in crate::conversion) struct CachedSearch {
    owner: Arc<()>,
    field: Arc<FieldContext>,
    settings: Settings,
    input: String,
    frontiers: Vec<Frontier>,
    maxima: HashMap<StartSpan, StartCounts>,
    english_ends: Vec<usize>,
    chinese_starts: Vec<usize>,
    exact_starts: Vec<bool>,
    exact_whole: bool,
    allow_verbatim: bool,
}

pub(super) struct Reuse<'a> {
    work: Option<&'a ConversionWork>,
    previous: Option<CachedSearch>,
    next: Option<CachedSearch>,
    pub(super) before: usize,
    bytes: usize,
}

impl<'a> Reuse<'a> {
    #[allow(clippy::too_many_arguments)]
    pub(super) fn new(
        work: Option<&'a ConversionWork>,
        owner: &Arc<()>,
        input: &Input<'_>,
        languages: EnabledLanguages,
        preview: bool,
        correction: Option<CorrectionSensitivity>,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        scoring: &ScoreSession<'_, '_>,
        english_ends: &[usize],
        chinese_starts: &[usize],
        exact_starts: &[bool],
        exact_whole: bool,
        allow_verbatim: bool,
    ) -> Self {
        let mut result = Self {
            work,
            previous: None,
            next: None,
            before: 0,
            bytes: 0,
        };
        let Some(work) = work else { return result };
        work.cache.reused.store(0, AtomicOrdering::Relaxed);
        let source = input.source_span(0, input.len());
        if source.len() > MAX_OUTPUT_BYTES {
            work.cache.clear();
            return result;
        }
        if work.is_cancelled() {
            return result;
        }
        let settings = Settings {
            languages,
            preview,
            correction,
            phrases: phrases
                .iter()
                .map(|v| {
                    (
                        v.spelling.to_owned(),
                        v.text.to_owned(),
                        v.language,
                        v.pinned,
                    )
                })
                .collect(),
            tokens: preferences
                .tokens
                .iter()
                .map(|v| {
                    (
                        v.spelling.to_owned(),
                        v.text.to_owned(),
                        v.language,
                        v.bonus.to_bits(),
                    )
                })
                .collect(),
            paths: preferences
                .paths
                .iter()
                .filter(|v| {
                    input
                        .position(v.consumed_bytes)
                        .is_some_and(|end| end <= input.len().min(MAX_SEARCH_UNITS))
                })
                .map(|v| {
                    (
                        v.consumed_bytes,
                        v.text.to_owned(),
                        v.language,
                        v.frequency.to_bits(),
                        v.contextual.to_bits(),
                    )
                })
                .collect(),
        };
        let previous = work
            .cache
            .search
            .try_lock()
            .ok()
            .and_then(|mut cache| cache.take());
        if let Some(previous) = previous.filter(|previous| {
            Arc::ptr_eq(&previous.owner, owner)
                && previous.field == scoring.field
                && previous.settings == settings
                && previous.exact_whole == exact_whole
                && previous.allow_verbatim == allow_verbatim
        }) {
            let old = Input::new(&previous.input);
            let common = (0..old.len().min(input.len()).min(MAX_SEARCH_UNITS))
                .take_while(|&i| {
                    old.source_span(i, i + 1) == input.source_span(i, i + 1)
                        && Language::ALL.iter().all(|&language| {
                            old.spelling(language)[i] == input.spelling(language)[i]
                        })
                })
                .count();
            let mut before = common.min(previous.frontiers.len());
            // Opening rewards for an unchanged consumed span must remain exact.
            for (span, value) in previous.maxima.iter().chain(&scoring.start_maxima) {
                if span.end < before
                    && !span.completion
                    && !span.corrected
                    && (previous.maxima.get(span) != Some(value)
                        || scoring.start_maxima.get(span) != Some(value))
                {
                    before = span.end;
                }
            }
            let checked_prefix = before;
            for i in 0..checked_prefix {
                if previous.english_ends.get(i) != english_ends.get(i)
                    || previous.exact_starts.get(i) != exact_starts.get(i)
                {
                    before = before.min(i + 1);
                }
                // A newly known Chinese start can create a verbatim edge ending
                // here from an earlier position, so this destination is dirty.
                if previous.chinese_starts.binary_search(&i).is_ok()
                    != chinese_starts.binary_search(&i).is_ok()
                {
                    before = before.min(i);
                }
            }
            result.before = before;
            result.previous = Some(previous);
        }
        result.bytes = source.len()
            + std::mem::size_of::<CachedSearch>()
            + 16_384
            + (input.len().min(MAX_SEARCH_UNITS) + 1) * std::mem::size_of::<Frontier>()
            + settings
                .phrases
                .iter()
                .map(|(s, t, ..)| {
                    s.len()
                        + t.len()
                        + std::mem::size_of::<(String, String, CandidateLanguage, bool)>()
                })
                .sum::<usize>()
            + settings
                .tokens
                .iter()
                .map(|(s, t, ..)| {
                    s.len()
                        + t.len()
                        + std::mem::size_of::<(String, String, CandidateLanguage, f64)>()
                })
                .sum::<usize>()
            + settings
                .paths
                .iter()
                .map(|(_, t, ..)| {
                    t.len() + std::mem::size_of::<(usize, String, CandidateLanguage, f64, f64)>()
                })
                .sum::<usize>()
            + scoring.start_maxima.capacity()
                * (std::mem::size_of::<(StartSpan, StartCounts)>() + 16)
            + (english_ends.len() + chinese_starts.len()) * std::mem::size_of::<usize>()
            + exact_starts.len();
        if result.bytes >= MAX_RETAINED_BYTES {
            result.before = 0;
            return result;
        }
        let mut frontiers = Vec::with_capacity(input.len().min(MAX_SEARCH_UNITS) + 1);
        frontiers.push(Frontier::default());
        result.next = Some(CachedSearch {
            owner: Arc::clone(owner),
            field: Arc::clone(&scoring.field),
            settings,
            input: source.to_owned(),
            frontiers,
            maxima: scoring.start_maxima.clone(),
            english_ends: english_ends.to_vec(),
            chinese_starts: chinese_starts.to_vec(),
            exact_starts: exact_starts.to_vec(),
            exact_whole,
            allow_verbatim,
        });
        result
    }

    pub(super) fn restore(&mut self, position: usize, frontier: &mut Frontier) {
        if position >= self.before {
            return;
        }
        if let Some(previous) = self.previous.as_mut() {
            let saved = &mut previous.frontiers[position];
            frontier.lanes = std::mem::take(&mut saved.lanes);
            frontier.private = std::mem::take(&mut saved.private);
            if let Some(work) = self.work {
                work.cache.reused.fetch_add(1, AtomicOrdering::Relaxed);
            }
        }
    }

    pub(super) fn retain(&mut self, position: usize, mut frontier: Frontier) {
        let Some(next) = self
            .next
            .as_mut()
            .filter(|next| next.frontiers.len() == position)
        else {
            return;
        };
        frontier.corrected = Beam::default();
        // Count shared trace allocations repeatedly: this deliberately
        // overestimates retained memory rather than missing shared ancestry.
        let bytes = frontier
            .beams()
            .map(|(_, beam)| {
                beam.paths.capacity() * std::mem::size_of::<Path>()
                    + beam
                        .paths
                        .iter()
                        .map(|path| {
                            path.output.capacity()
                                + std::iter::successors(Some(path.trace.as_ref()), |node| {
                                    node.previous.as_deref()
                                })
                                .map(|node| {
                                    std::mem::size_of::<Trace>()
                                        + std::mem::size_of::<EdgeDetails>()
                                        + 64
                                        + node.details.cuts.capacity()
                                            * std::mem::size_of::<usize>()
                                        + node.details.confirmation.as_ref().map_or(0, |rows| {
                                            rows.capacity()
                                                * std::mem::size_of::<ConversionBoundary>()
                                        })
                                })
                                .sum::<usize>()
                        })
                        .sum::<usize>()
            })
            .sum::<usize>();
        if self.bytes.saturating_add(bytes) <= MAX_RETAINED_BYTES {
            self.bytes += bytes;
            next.frontiers.push(frontier);
        }
    }

    pub(super) fn finish(self) {
        if let Some(work) = self.work.filter(|work| !work.is_cancelled())
            && let Ok(mut cache) = work.cache.search.try_lock()
        {
            work.cache.retained.store(
                if self.next.is_some() { self.bytes } else { 0 },
                AtomicOrdering::Relaxed,
            );
            *cache = self.next;
        }
    }
}

// A cache is intentionally independent of the resource lifetime: frontiers
// contain owned output, source offsets and numeric word IDs only.
const _: fn() = || {
    fn send<T: Send>() {}
    send::<ConversionCache>();
};
