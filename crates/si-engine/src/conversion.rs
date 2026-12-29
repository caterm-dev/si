#[cfg(test)]
mod app_index_tests;
mod cache;
mod context;
mod grouped;
mod input;
mod lookup;
pub(crate) use lookup::RuntimeLookup;
mod pool;
mod prediction;
mod query;
mod ranking;
mod reranking;
mod scoring;
mod search;
mod start_competition;
mod work;

use si_lexicon::{IndexId, WordId};
use std::sync::Arc;

use self::input::Input;
use self::lookup::Lookup;
use self::scoring::Scoring;
use crate::resources::{EngineConfig, EngineResources, PinyinCorrectionConfig};
use crate::text_boundaries::last_fragment;
pub use context::PrecedingTextCache;
pub use grouped::GroupedCandidate;
pub use pool::{CandidatePool, CandidatePoolInspector, PoolEntry, PoolOptions, PoolToken};
pub use reranking::SmallReranker;
pub use work::{ConversionCache, ConversionWork};

const MAX_OUTPUT_BYTES: usize = 4_096;

/// Languages eligible for dictionary lookup in one request.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct EnabledLanguages {
    pub chinese: bool,
    pub english: bool,
}

impl Default for EnabledLanguages {
    fn default() -> Self {
        Self {
            chinese: true,
            english: true,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd)]
pub enum CandidateLanguage {
    Chinese,
    English,
    Mixed,
    Literal,
}

/// The single key edit used by a Pinyin suggestion.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum CorrectionKind {
    MissingKey,
    NeighborKey,
    AdjacentSwap,
}

/// The edited dictionary word's span in the original UTF-8 input.
#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub struct Correction {
    pub kind: CorrectionKind,
    pub word_start_bytes: usize,
    pub word_end_bytes: usize,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
#[repr(C)]
pub struct ConversionBoundary {
    pub source_bytes: usize,
    pub output_bytes: usize,
}

/// An explicitly saved code, supplied transiently for this request.
pub struct PersonalPhrase<'a> {
    pub spelling: &'a str,
    pub text: &'a str,
    pub language: CandidateLanguage,
    pub pinned: bool,
}

/// A transient frequency preference from a previously selected single-language word.
pub struct TokenPreference<'a> {
    pub spelling: &'a str,
    pub text: &'a str,
    pub language: CandidateLanguage,
    pub bonus: f64,
}

/// A preference for one complete output of a specific consumed source span.
pub struct PathPreference<'a> {
    pub consumed_bytes: usize,
    pub text: &'a str,
    pub language: CandidateLanguage,
    pub frequency: f64,
    pub contextual: f64,
}

#[derive(Clone, Copy, Default)]
pub struct ConversionPreferences<'a> {
    pub tokens: &'a [TokenPreference<'a>],
    pub paths: &'a [PathPreference<'a>],
}

/// Optional scoring stages selected independently for a single conversion.
#[derive(Clone, Copy, Default)]
pub struct ConversionOptions<'a> {
    pub correction: Option<CorrectionSensitivity>,
    pub reranker: Option<&'a SmallReranker>,
}

/// One possible conversion of a prefix or the whole input.
#[derive(Clone, Debug, PartialEq)]
pub struct Candidate {
    pub text: String,
    pub language: CandidateLanguage,
    /// Exact length in UTF-8 bytes from the start of the original input.
    pub consumed_bytes: usize,
    /// Lexical score before any transient token or whole-path preference.
    pub score_bits: Option<f64>,
    /// Transient change in log probability from the host field's preceding text.
    pub context_adjustment: f64,
    /// Bounded conditional-probability or BOS-only adjustment from the optional character model.
    pub reranking_bonus: f64,
    /// The last word extends the typed spelling.
    pub completion: bool,
    /// Lexical units in the strongest derivation, with direct-word evidence retained.
    pub lexical_tokens: usize,
    /// Cumulative syllable counts per word for exact, one-Han-per-syllable Chinese paths.
    pub word_ends: Vec<usize>,
    /// Syllable and word boundaries in original UTF-8 bytes.
    pub source_boundaries: Vec<usize>,
    /// Aligned source and output boundaries from leading exact Chinese words.
    pub confirmation_boundaries: Vec<ConversionBoundary>,
    pub personal: bool,
    pub preferred: bool,
    pub verbatim: bool,
    /// Whole-input typo suggestion requiring explicit acceptance by the caller.
    pub correction: Option<Correction>,
    pub token_bonus: f64,
}

impl Candidate {
    pub fn is_corrected(&self) -> bool {
        self.correction.is_some()
    }

    /// Select a default for whole-input acceptance without accepting a typo suggestion.
    /// The original-text row remains eligible when no ordinary whole result exists.
    pub fn default_for_whole_input(rows: &[Self], input_bytes: usize) -> Option<&Self> {
        rows.iter()
            .find(|row| row.consumed_bytes == input_bytes && !row.is_corrected())
    }
}

/// Confidence margin over the best complete exact path, in bits.
#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum CorrectionSensitivity {
    #[default]
    Conservative,
    HigherRecall,
}

impl CorrectionSensitivity {
    fn margin(self, config: PinyinCorrectionConfig) -> f64 {
        match self {
            Self::Conservative => config.conservative_correction_minimum_lead_bits,
            Self::HigherRecall => config.higher_recall_correction_minimum_lead_bits,
        }
    }
}

/// Reuse this engine across requests. Construction indexes dictionary
/// readings. Candidate generation uses the loaded resources in memory.
pub struct CandidateEngine<'a> {
    identity: Arc<()>,
    config: EngineConfig,
    pinyin_correction: Option<CorrectionSensitivity>,
    lookup: Arc<Lookup<'a>>,
    scoring: Scoring<'a>,
    context: Option<context::Context<'a>>,
}

impl<'a> CandidateEngine<'a> {
    pub fn new(base: &'a EngineResources, user: Option<&'a EngineResources>) -> Self {
        Self::new_with_config(base, user, EngineConfig::default())
    }

    /// Capture validated tuning before indexing resources. Conversion performs no config I/O.
    pub fn new_with_config(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        config: EngineConfig,
    ) -> Self {
        Self::with_app_config(base, user, None, config)
    }

    /// Independent resources for the active app only. Counts and word IDs stay local
    /// to each paired lexicon/gram snapshot; conversion performs no resource I/O.
    pub fn with_app(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        app: Option<&'a EngineResources>,
    ) -> Self {
        Self::with_app_config(base, user, app, EngineConfig::default())
    }

    pub fn with_app_config(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        app: Option<&'a EngineResources>,
        config: EngineConfig,
    ) -> Self {
        let resident = Self::indexed(base, None, None, config);
        let resident = if let Some(user) = user {
            resident.user_snapshot(user)
        } else {
            resident
        };
        if let Some(app) = app {
            resident.app_snapshot(app)
        } else {
            resident
        }
    }

    fn indexed(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        app: Option<&'a EngineResources>,
        config: EngineConfig,
    ) -> Self {
        let lookup = if let Some(runtime) = &base.runtime {
            runtime.lookup.bind(base.lexicon(), config)
        } else {
            Lookup::new(
                base.lexicon(),
                user.map(EngineResources::lexicon),
                app.map(EngineResources::lexicon),
                config,
            )
        };
        let scoring = Scoring::with_app(base, user, app, config);
        let user_with_grams = user.filter(|user| user.grams().is_some());
        let app_with_grams = app.filter(|app| app.grams().is_some());
        let context = Some({
            context::Context::with_app(
                base.lexicon(),
                user_with_grams.map(EngineResources::lexicon),
                app_with_grams.map(EngineResources::lexicon),
                config.field_context,
                base.runtime.as_ref(),
            )
        });
        Self {
            config,
            pinyin_correction: None,
            identity: Arc::new(()),
            lookup: Arc::new(lookup),
            scoring,
            context,
        }
    }

    /// Best-effort reclamation under memory pressure. Never wait for a query
    /// or invalidate the dictionary, scoring state or active client requests.
    pub fn trim_caches(&self) {
        self.lookup.trim_prefixes();
        self.scoring.trim_contexts();
    }

    /// Share the immutable base written-text index with background user/app
    /// ingestion. It borrows the same base resources as this engine.
    pub fn base_text_index(&self) -> Arc<crate::segmentation::Segmenter<'a>> {
        self.context
            .as_ref()
            .expect("indexed field context")
            .base_text_index()
    }

    /// Replace global-user evidence with a sparse immutable overlay over the
    /// shared base index. The new snapshot retains no previous user/app layer.
    /// Call off the key-event path; existing requests remain valid independently.
    pub fn user_snapshot(&self, user: &'a EngineResources) -> Self {
        self.prepare_pinyin_correction();
        let (base, _) = self.scoring.lexicons();
        let lookup =
            Lookup::user_snapshot(Arc::clone(&self.lookup), base, user.lexicon(), self.config);
        let context = self
            .context
            .as_ref()
            .map(|context| context.user_snapshot(user.grams().map(|_| user.lexicon())));
        let mut result = Self {
            config: self.config,
            pinyin_correction: None,
            identity: Arc::new(()),
            lookup: Arc::new(lookup),
            scoring: self.scoring.user_snapshot(user),
            context,
        };
        result.set_correction_sensitivity(self.pinyin_correction);
        result
    }

    /// Prepare an immutable active-app view, sharing the resident base/user lookup,
    /// correction index, base statistics and written-text segmentation tables.
    /// Call off the key-event path. Existing snapshots remain valid independently.
    pub fn app_snapshot(&self, app: &'a EngineResources) -> Self {
        self.prepare_pinyin_correction();
        let scoring = self.scoring.app_snapshot(app);
        let (base, user) = self.scoring.lexicons();
        let lookup = Lookup::app_snapshot(
            Arc::clone(&self.lookup),
            base,
            user,
            app.lexicon(),
            self.config,
        );
        let context = self
            .context
            .as_ref()
            .map(|context| context.app_snapshot(app.lexicon()));
        let mut result = Self {
            config: self.config,
            pinyin_correction: None,
            identity: Arc::new(()),
            lookup: Arc::new(lookup),
            scoring,
            context,
        };
        result.set_correction_sensitivity(self.pinyin_correction);
        result
    }

    /// Enable bounded Pinyin typo suggestions. Disabled by default.
    pub fn with_pinyin_correction(self, enabled: bool) -> Self {
        self.with_correction_sensitivity(enabled.then_some(CorrectionSensitivity::default()))
    }

    /// Set how strongly a suggestion must beat ordinary decoding. None disables correction.
    pub fn with_correction_sensitivity(
        mut self,
        sensitivity: Option<CorrectionSensitivity>,
    ) -> Self {
        self.set_correction_sensitivity(sensitivity);
        self
    }

    /// Configure correction before querying candidates.
    pub fn set_correction_sensitivity(&mut self, sensitivity: Option<CorrectionSensitivity>) {
        if sensitivity.is_some() {
            self.prepare_pinyin_correction();
        }
        self.pinyin_correction = sensitivity;
    }

    /// Prepare the immutable index before requesting correction on a shared engine.
    pub fn prepare_pinyin_correction(&self) {
        self.lookup
            .prepare_corrections(|word| self.scoring.unigram(word).personalized);
    }

    /// Return ranked candidates and one exact literal for nonempty input.
    pub fn candidates(&self, text: &str, languages: EnabledLanguages) -> Vec<Candidate> {
        self.convert(
            text,
            languages,
            false,
            &[],
            ConversionPreferences::default(),
        )
    }

    /// Provisional candidates from a smaller search beam.
    pub fn preview(&self, text: &str, languages: EnabledLanguages) -> Vec<Candidate> {
        self.convert(text, languages, true, &[], ConversionPreferences::default())
    }

    /// Check an exact English prefix independently of the enabled languages.
    pub fn has_english_word_prefix(&self, text: &str, minimum: usize) -> bool {
        let input = Input::new(text);
        let mut found = false;
        self.lookup
            .visit(Language::English, &input, 0, input.len(), |entry| {
                found |= entry.missing == 0 && entry.end >= minimum;
            });
        found
    }

    pub fn convert(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
    ) -> Vec<Candidate> {
        self.convert_with_options(
            text,
            languages,
            preview,
            phrases,
            preferences,
            None,
            ConversionOptions {
                correction: self.pinyin_correction,
                reranker: None,
            },
        )
    }

    /// Convert `text` with transient committed field text preceding the composition.
    /// An empty string confirms fragment start; use `convert` for unavailable context.
    pub fn convert_with_context(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        preceding_text: &str,
    ) -> Vec<Candidate> {
        self.convert_with_correction(
            text,
            languages,
            preview,
            phrases,
            preferences,
            preceding_text,
            self.pinyin_correction,
        )
    }

    /// Use a per-request mode. Shared-engine callers must prepare the index first.
    #[allow(clippy::too_many_arguments)]
    pub fn convert_with_correction(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        preceding_text: &str,
        correction: Option<CorrectionSensitivity>,
    ) -> Vec<Candidate> {
        self.convert_with_options(
            text,
            languages,
            preview,
            phrases,
            preferences,
            Some(preceding_text),
            ConversionOptions {
                correction,
                reranker: None,
            },
        )
    }

    /// `None` means unavailable context; `Some("")` confirms an empty committed prefix.
    #[allow(clippy::too_many_arguments)]
    pub fn convert_with_options(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        preceding_text: Option<&str>,
        options: ConversionOptions<'_>,
    ) -> Vec<Candidate> {
        self.convert_with_cached_context(
            text,
            languages,
            preview,
            phrases,
            preferences,
            preceding_text,
            options,
            None,
        )
    }

    /// Reuse preceding-text preparation within a client/session. Resource/config
    /// identity and exact final-fragment bytes are checked before each cache hit.
    #[allow(clippy::too_many_arguments)]
    pub fn convert_with_cached_context(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        preceding_text: Option<&str>,
        options: ConversionOptions<'_>,
        cache: Option<&PrecedingTextCache>,
    ) -> Vec<Candidate> {
        self.convert_with_work(
            text,
            languages,
            preview,
            phrases,
            preferences,
            preceding_text,
            options,
            cache,
            None,
        )
    }

    /// A cancelled request returns no candidates and never publishes cached
    /// search state. Callers must reject it rather than present it as a result.
    #[allow(clippy::too_many_arguments)]
    pub fn convert_with_work(
        &self,
        text: &str,
        languages: EnabledLanguages,
        preview: bool,
        phrases: &[PersonalPhrase<'_>],
        preferences: ConversionPreferences<'_>,
        preceding_text: Option<&str>,
        options: ConversionOptions<'_>,
        cache: Option<&PrecedingTextCache>,
        work: Option<&ConversionWork>,
    ) -> Vec<Candidate> {
        if work.is_some_and(ConversionWork::is_cancelled) {
            return Vec::new();
        }
        if text.is_empty() {
            if let Some(work) = work {
                work.cache.clear();
            }
            return Vec::new();
        }
        let mut candidates = if languages.chinese || languages.english {
            let history = self
                .context
                .as_ref()
                .map_or_else(Default::default, |context| {
                    context.history(preceding_text, &self.scoring, cache)
                });
            let personal = Lookup::personal(phrases, self.config);
            search::run(
                &Input::new(text),
                languages,
                &self.lookup,
                self.scoring.session(history),
                preview,
                &personal,
                preferences,
                options.correction,
                self.config,
                options.reranker.filter(|_| !preview).map(|model| {
                    (
                        model,
                        preceding_text.map(last_fragment).unwrap_or_default(),
                        text.len(),
                    )
                }),
                &self.identity,
                phrases,
                work,
            )
        } else {
            if let Some(work) = work {
                work.cache.clear();
            }
            Vec::new()
        };
        if work.is_some_and(ConversionWork::is_cancelled) {
            return Vec::new();
        }
        candidates.push(Candidate {
            text: text.to_owned(),
            language: CandidateLanguage::Literal,
            consumed_bytes: text.len(),
            score_bits: None,
            context_adjustment: 0.0,
            reranking_bonus: 0.0,
            completion: false,
            lexical_tokens: 0,
            word_ends: Vec::new(),
            source_boundaries: Vec::new(),
            confirmation_boundaries: Vec::new(),
            personal: false,
            preferred: false,
            verbatim: false,
            correction: None,
            token_bonus: 0.0,
        });
        candidates
    }
}

#[derive(Clone, Copy, Debug, Eq, Hash, Ord, PartialEq, PartialOrd)]
enum Language {
    Chinese,
    English,
}

impl Language {
    const ALL: [Self; 2] = [Self::Chinese, Self::English];

    fn from_index(index: IndexId) -> Option<Self> {
        match index {
            IndexId(0) => Some(Self::Chinese),
            IndexId(1) => Some(Self::English),
            _ => None,
        }
    }

    fn enabled(self, languages: EnabledLanguages) -> bool {
        match self {
            Self::Chinese => languages.chinese,
            Self::English => languages.english,
        }
    }

    fn mask(self) -> usize {
        1 << self as usize
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, Hash, PartialEq)]
struct WordIds {
    base: Option<WordId>,
    user: Option<WordId>,
    app: Option<WordId>,
}
