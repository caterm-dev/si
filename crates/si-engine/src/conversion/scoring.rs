use std::cell::OnceCell;
use std::collections::{HashMap, HashSet};
use std::hash::BuildHasherDefault;
use std::sync::{Arc, Mutex};

use si_gram::{Context, GramModel, MAX_ORDER};
use si_lexicon::{Lexicon, WordId};

use super::cache::IdHasher;
use super::context::FieldContext;
use super::lookup::Lexeme;
use super::{Language, WordIds};
use crate::resources::{
    EngineConfig, EngineResources, SpellingScoringConfig, StatisticalScoringConfig,
};
use crate::text_boundaries::START_TOKEN;

#[derive(Clone, Copy, Eq, PartialEq)]
pub(super) enum ModelKind {
    Base,
    User,
    App,
}

const HISTORY_WORDS: usize = MAX_ORDER - 1;
const CONTEXT_CACHE_CAPACITY: usize = 8_192;

#[derive(Clone, Copy)]
struct Corpus<'a> {
    lexicon: &'a Lexicon,
    grams: Option<&'a GramModel>,
    history_limit: usize,
    total_count: f64,
}

impl<'a> Corpus<'a> {
    fn new(resources: &'a EngineResources) -> Self {
        let total_count = resources
            .lexicon()
            .counts()
            .iter()
            .map(|&count| count as f64)
            .sum();
        let grams = resources.grams();
        // Preserve the existing search history for models through order four.
        let history_limit = grams
            .and_then(|grams| grams.sizes().iter().rposition(|&size| size != 0))
            .map_or(3, |order_index| (order_index + 1).max(3));
        Self {
            lexicon: resources.lexicon(),
            grams,
            history_limit,
            total_count,
        }
    }

    fn count(self, id: Option<WordId>) -> f64 {
        id.and_then(|id| self.lexicon.count(id))
            .map_or(0.0, |count| count as f64)
    }

    fn frequency(self, count: f64) -> f64 {
        count / self.total_count.max(1.0)
    }
}

pub(super) struct Scoring<'a> {
    config: EngineConfig,
    base: Corpus<'a>,
    base_incoming: Arc<Vec<f64>>,
    start_token: Option<WordId>,
    user: Option<Corpus<'a>>,
    app: Option<Corpus<'a>>,
    base_contexts: Arc<Mutex<Option<ContextCache<'a>>>>,
    user_contexts: Arc<Mutex<Option<ContextCache<'a>>>>,
    app_contexts: Mutex<Option<ContextCache<'a>>>,
}

impl<'a> Scoring<'a> {
    #[cfg(test)]
    pub(super) fn new(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        config: EngineConfig,
    ) -> Self {
        Self::with_app(base, user, None, config)
    }

    pub(super) fn with_app(
        base: &'a EngineResources,
        user: Option<&'a EngineResources>,
        app: Option<&'a EngineResources>,
        config: EngineConfig,
    ) -> Self {
        let app = app
            .map(Corpus::new)
            .filter(|corpus| !corpus.lexicon.is_empty());
        let incoming = base.runtime.as_ref().map(|r| &r.incoming);
        let base = Corpus::new(base);
        // Count exact lexeme IDs, once per immutable resource snapshot. A word
        // absent from the corpus tokenization cannot supply negative evidence.
        let mut base_incoming = vec![0.0; base.lexicon.len()];
        if let Some(incoming) = incoming {
            for &(id, mass) in incoming {
                base_incoming[id as usize] = mass;
            }
        } else if let Some(grams) = base.grams {
            for ([_, next], count) in grams.bigrams() {
                base_incoming[next.0 as usize] += count as f64;
            }
        }
        let user = user
            .map(Corpus::new)
            .filter(|corpus| !corpus.lexicon.is_empty());
        let start_token = base
            .lexicon
            .words_for_text(START_TOKEN)
            .find(|word| word.reading.is_none() && word.count == 0)
            .map(|word| word.id);
        let has_starts = start_token
            .zip(base.grams)
            .is_some_and(|(id, grams)| grams.context(&[id]).continuations().next().is_some());
        Self {
            config,
            base,
            base_incoming: Arc::new(base_incoming),
            start_token: start_token.filter(|_| has_starts),
            user,
            app,
            base_contexts: Arc::new(Mutex::new(Some(ContextCache::default()))),
            user_contexts: Arc::new(Mutex::new(Some(ContextCache::default()))),
            app_contexts: Mutex::new(Some(ContextCache::default())),
        }
    }

    pub(super) fn lexicons(&self) -> (&'a Lexicon, Option<&'a Lexicon>) {
        (self.base.lexicon, self.user.map(|user| user.lexicon))
    }

    pub(super) fn visit_base_continuations(
        &self,
        history: History,
        mut visit: impl FnMut(usize, &'a str, u64),
    ) {
        let Some(grams) = self.base.grams else { return };
        for key in context_keys(history.base).rev() {
            for (id, count) in grams.context(&key.ids[..key.len]).continuations() {
                if let Some(text) = self.base.lexicon.text(id) {
                    visit(key.len, text, count);
                }
            }
        }
    }

    pub(super) fn user_snapshot(&self, user: &'a EngineResources) -> Self {
        Self {
            config: self.config,
            base: self.base,
            base_incoming: Arc::clone(&self.base_incoming),
            start_token: self.start_token,
            user: Some(Corpus::new(user)).filter(|corpus| !corpus.lexicon.is_empty()),
            app: None,
            base_contexts: Arc::clone(&self.base_contexts),
            user_contexts: Arc::new(Mutex::new(Some(ContextCache::default()))),
            app_contexts: Mutex::new(Some(ContextCache::default())),
        }
    }

    pub(super) fn app_snapshot(&self, app: &'a EngineResources) -> Self {
        Self {
            config: self.config,
            base: self.base,
            user: self.user,
            app: Some(Corpus::new(app)).filter(|corpus| !corpus.lexicon.is_empty()),
            base_incoming: Arc::clone(&self.base_incoming),
            start_token: self.start_token,
            base_contexts: Arc::clone(&self.base_contexts),
            user_contexts: Arc::clone(&self.user_contexts),
            app_contexts: Mutex::new(Some(ContextCache::default())),
        }
    }

    pub(super) fn has_user(&self) -> bool {
        self.user.is_some() || self.app.is_some()
    }

    /// A history-independent upper bound for every base lexical edge. Used only
    /// by the explicitly constructed offline pool inspector, never on a key event.
    pub(super) fn lexical_upper_scores(&self) -> Vec<f64> {
        let priors: Vec<_> = self
            .base
            .lexicon
            .words()
            .map(|word| self.base.frequency(word.count as f64))
            .collect();
        let mut upper: Vec<_> = priors.iter().copied().map(probability_bits).collect();
        if let Some(grams) = self.base.grams {
            upper_table(
                grams.bigrams(),
                &priors,
                &mut upper,
                self.config.statistical_scoring,
            );
            upper_table(
                grams.trigrams(),
                &priors,
                &mut upper,
                self.config.statistical_scoring,
            );
        }
        upper
    }

    pub(super) fn sentence_start(&self) -> History {
        let start = self.start_token.map(|id| StartHistory {
            history: HistoryIds::default().with_word(Some(id), self.base.history_limit),
            remaining: self
                .base
                .grams
                .and_then(|grams| grams.sizes().iter().rposition(|&size| size != 0))
                .map_or(0, |order| order + 1),
            counts: StartCounts::default(),
            maxima: StartCounts::default(),
        });
        History {
            start,
            ..History::default()
        }
    }

    pub(super) fn unigram(&self, word: Lexeme<'_>) -> Scores {
        let base = self.base.frequency(self.base.count(word.ids.base));
        let personalized = self.user.map_or(base, |user| {
            boost_user_unigram(
                base,
                user,
                user.count(word.ids.user),
                self.config.statistical_scoring,
            )
        });
        Scores {
            base,
            personalized: self.app.map_or(personalized, |app| {
                let config = self.config.statistical_scoring;
                let weight = config.app_unigram_boost_weight_limit * app.total_count
                    / (app.total_count + config.app_unigram_prior_count);
                boost(personalized, app.frequency(app.count(word.ids.app)), weight)
            }),
        }
    }

    pub(super) fn extend_history(
        &self,
        previous: History,
        language: Language,
        ids: WordIds,
    ) -> History {
        History {
            base: previous.base.with_word(ids.base, self.base.history_limit),
            user: previous
                .user
                .with_word(ids.user, self.user.map_or(3, |user| user.history_limit)),
            app: previous
                .app
                .with_word(ids.app, self.app.map_or(3, |app| app.history_limit)),
            last: Some(language),
            start: previous.start,
        }
    }

    pub(super) fn source_history(&self, history: History, source: ModelKind) -> History {
        let (corpus, mut ids) = match source {
            ModelKind::Base => (Some(self.base), history.base),
            ModelKind::User => (self.user, history.user),
            ModelKind::App => (self.app, history.app),
        };
        let limit = corpus
            .and_then(|corpus| corpus.grams)
            .and_then(|grams| grams.sizes().iter().rposition(|&size| size != 0))
            .map_or(0, |index| index + 1);
        ids.len = ids.len.min(if source == ModelKind::Base {
            limit.min(2)
        } else {
            limit
        });
        ids.ids[ids.len..].fill(WordId(0));
        let mut history = History::default();
        match source {
            ModelKind::Base => history.base = ids,
            ModelKind::User => history.user = ids,
            ModelKind::App => history.app = ids,
        }
        history
    }

    pub(super) fn session(&self, field: Arc<FieldContext>) -> ScoreSession<'_, 'a> {
        // Each immutable corpus leases its own memo without waiting. Equal
        // numeric IDs in a replaced user/app snapshot cannot reuse old gram rows.
        let lease = |cache: &Mutex<Option<ContextCache<'a>>>| {
            cache
                .try_lock()
                .ok()
                .and_then(|mut cached| cached.take())
                .unwrap_or_default()
        };
        let base = lease(&self.base_contexts);
        let user = lease(&self.user_contexts);
        let app = lease(&self.app_contexts);
        ScoreSession {
            model: self,
            field,
            start_maxima: HashMap::new(),
            contexts: ContextCaches { base, user, app },
        }
    }
}

fn upper_table<const N: usize>(
    rows: impl Iterator<Item = ([WordId; N], u64)> + Clone,
    priors: &[f64],
    upper: &mut [f64],
    config: StatisticalScoringConfig,
) {
    let mut rows = rows.peekable();
    while let Some((first, _)) = rows.peek().copied() {
        let group = rows.clone();
        let mut mass = 0.0;
        let mut length = 0;
        while rows
            .peek()
            .is_some_and(|(key, _)| key[..N - 1] == first[..N - 1])
        {
            mass += rows.next().unwrap().1 as f64;
            length += 1;
        }
        for (key, count) in group.take(length) {
            let id = key[N - 1].0 as usize;
            let score = probability_bits(reward_base_gram(
                priors[id],
                BaseGram {
                    count: count as f64,
                    mass,
                    order: N,
                },
                config,
            ));
            upper[id] = upper[id].max(score);
        }
    }
}

#[derive(Clone, Copy, Default)]
pub(super) struct Scores {
    pub(super) base: f64,
    pub(super) personalized: f64,
}

/// Request-local scoring inputs shared by paths through the same lexical edge.
pub(super) struct WordScore<'a> {
    word: Lexeme<'a>,
    unigram: OnceCell<Scores>,
}

impl<'a> WordScore<'a> {
    pub(super) fn new(word: Lexeme<'a>) -> Self {
        Self {
            word,
            unigram: OnceCell::new(),
        }
    }
}

impl std::ops::Add for Scores {
    type Output = Self;

    fn add(self, other: Self) -> Self {
        Self {
            base: self.base + other.base,
            personalized: self.personalized + other.personalized,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
struct HistoryIds {
    ids: [WordId; HISTORY_WORDS],
    len: usize,
}

impl Default for HistoryIds {
    fn default() -> Self {
        Self {
            ids: [WordId(0); HISTORY_WORDS],
            len: 0,
        }
    }
}

impl HistoryIds {
    fn with_word(mut self, id: Option<WordId>, limit: usize) -> Self {
        let Some(id) = id else { return Self::default() };
        for index in (1..limit).rev() {
            self.ids[index] = self.ids[index - 1];
        }
        self.ids[0] = id;
        self.len = (self.len + 1).min(limit);
        self
    }
}

#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub(super) struct StartHistory {
    history: HistoryIds,
    pub(super) remaining: usize,
    pub(super) counts: StartCounts,
    maxima: StartCounts,
}

/// Keep boundary orders separate: their competitor maxima need not be equal.
#[derive(Clone, Copy, Debug, Default, Eq, Hash, PartialEq)]
pub(super) struct StartCounts([u64; HISTORY_WORDS]);

impl StartCounts {
    pub(super) fn include(&mut self, other: Self) {
        for (maximum, count) in self.0.iter_mut().zip(other.0) {
            *maximum = (*maximum).max(count);
        }
    }

    pub(super) fn is_empty(self) -> bool {
        self.0.iter().all(|&count| count == 0)
    }

    fn reward(self, maxima: Self, limit: f64) -> f64 {
        self.0
            .into_iter()
            .zip(maxima.0)
            .map(|(count, maximum)| start_reward(count, maximum, limit))
            .fold(0.0, f64::max)
    }
}

/// Complete spelling matches compete independently of unfinished completions
/// and edited spellings, so pending suffixes cannot change an exact prefix reward.
#[derive(Clone, Copy, Eq, Hash, PartialEq)]
pub(super) struct StartSpan {
    pub(super) end: usize,
    pub(super) completion: bool,
    pub(super) corrected: bool,
}

#[derive(Clone, Copy, Debug, Default, Eq, Hash, PartialEq)]
pub(super) struct History {
    base: HistoryIds,
    user: HistoryIds,
    app: HistoryIds,
    last: Option<Language>,
    start: Option<StartHistory>,
}

impl History {
    /// Base lexical rewards depend on at most two preceding IDs. Preserve the
    /// separate opening state: higher-order sentence-start counts still matter.
    pub(super) fn base_suffix_key(mut self) -> Self {
        self.base.len = self.base.len.min(2);
        self.base.ids[self.base.len..].fill(WordId(0));
        self.user = HistoryIds::default();
        self.app = HistoryIds::default();
        self
    }

    pub(super) fn is_empty(self) -> bool {
        self.base.len == 0 && self.user.len == 0 && self.app.len == 0
    }
    pub(super) fn last(self) -> Option<Language> {
        self.last
    }

    pub(super) fn has_start(self) -> bool {
        self.start.is_some()
    }

    pub(super) fn start_adjustment(self, reward_limit: f64) -> Option<Scores> {
        self.start.map(|start| Scores {
            base: start.counts.reward(start.maxima, reward_limit),
            personalized: start.counts.reward(start.maxima, reward_limit),
        })
    }

    /// A longer observed prefix may change the reward while the boundary remains in range.
    pub(super) fn context_upper(self, current: Scores, reward_limit: f64) -> Scores {
        if self.start.is_some() {
            Scores {
                base: reward_limit,
                personalized: reward_limit,
            }
        } else {
            current
        }
    }
}

#[derive(Clone, Copy, Eq, Hash, PartialEq)]
struct ContextKey {
    ids: [WordId; HISTORY_WORDS],
    len: usize,
}

struct Prepared<'a> {
    context: Context<'a>,
    mass: f64,
}

#[derive(Clone, Copy)]
struct BaseGram {
    count: f64,
    mass: f64,
    order: usize,
}

// Keys contain only bounded dictionary IDs. Full equality still guards every
// hit; no output text or canonical candidate identity uses this fast hash.
type ContextCache<'a> = HashMap<ContextKey, Prepared<'a>, BuildHasherDefault<IdHasher>>;

#[derive(Default)]
struct ContextCaches<'a> {
    base: ContextCache<'a>,
    user: ContextCache<'a>,
    app: ContextCache<'a>,
}

type Continuations = HashMap<WordId, f64, BuildHasherDefault<IdHasher>>;

pub(super) struct CompletionBounds {
    base: Continuations,
    user: Continuations,
    app: Continuations,
}

pub(super) struct ScoreSession<'model, 'data> {
    model: &'model Scoring<'data>,
    pub(super) field: Arc<FieldContext>,
    pub(super) start_maxima: HashMap<StartSpan, StartCounts>,
    contexts: ContextCaches<'data>,
}

pub(super) fn verbatim_score(units: usize) -> f64 {
    -24.0 - (units as f64) * 4.0
}

impl ScoreSession<'_, '_> {
    pub(super) fn initial_start(&self) -> Option<StartHistory> {
        self.field.start.start
    }

    pub(super) fn set_start_maxima(&mut self, maxima: HashMap<StartSpan, StartCounts>) {
        self.start_maxima = maxima;
    }

    pub(super) fn advance_start(
        &mut self,
        mut start: StartHistory,
        word: Option<WordId>,
    ) -> StartHistory {
        start.maxima = StartCounts::default();
        if start.remaining > 0 {
            let key = context_keys(start.history)
                .last()
                .expect("start marker history");
            start.counts.0[start.history.len - 1] = self
                .model
                .base
                .grams
                .and_then(|grams| {
                    let row = prepare_context(&mut self.contexts.base, grams, key);
                    word.and_then(|id| row.context.count(id))
                })
                .unwrap_or(0);
            start.remaining = if word.is_some() {
                start.remaining - 1
            } else {
                0
            };
            start.history = if start.remaining > 0 {
                start.history.with_word(word, self.model.base.history_limit)
            } else {
                HistoryIds::default()
            };
        }
        start
    }

    /// Enumerate observed highest-order continuations separately from the
    /// lower-order evidence carried through equivalent lexical continuations.
    pub(super) fn final_start_words(
        &mut self,
        start: StartHistory,
    ) -> Option<impl Iterator<Item = WordId> + '_> {
        if start.remaining != 1 {
            return None;
        }
        let grams = self.model.base.grams?;
        let key = context_keys(start.history)
            .last()
            .expect("start marker history");
        let row = prepare_context(&mut self.contexts.base, grams, key);
        Some(row.context.continuations().map(|(id, _)| id))
    }

    pub(super) fn completion_bounds(
        &mut self,
        histories: impl Iterator<Item = History>,
    ) -> CompletionBounds {
        let histories: Vec<_> = histories.collect();
        CompletionBounds {
            base: completion_continuations(
                &mut self.contexts.base,
                self.model.base.grams,
                histories.iter().map(|history| history.base),
            ),
            user: completion_continuations(
                &mut self.contexts.user,
                self.model.user.and_then(|user| user.grams),
                histories.iter().map(|history| history.user),
            ),
            app: completion_continuations(
                &mut self.contexts.app,
                self.model.app.and_then(|app| app.grams),
                histories.iter().map(|history| history.app),
            ),
        }
    }

    pub(super) fn completion_upper_bits(
        &self,
        bounds: &CompletionBounds,
        word: &WordScore<'_>,
        missing: usize,
    ) -> f64 {
        let unigram = word
            .unigram
            .get_or_init(|| self.model.unigram(word.word))
            .personalized;
        let base = word.word.ids.base.and_then(|id| bounds.base.get(&id));
        let user = word.word.ids.user.and_then(|id| bounds.user.get(&id));
        let app = word.word.ids.app.and_then(|id| bounds.app.get(&id));
        // A base reward never exceeds log2(continuation / prior), so the
        // resulting probability and user boosts stay below their largest input.
        // The personalized unigram is also an upper bound on the base unigram.
        let upper = unigram
            .max(base.copied().unwrap_or_default())
            .max(user.copied().unwrap_or_default())
            .max(app.copied().unwrap_or_default());
        // Allow for accumulated rounding in rewards and the optimistic score.
        probability_bits(upper) - completion_cost(self.model.config.spelling_scoring, missing)
            + 1e-9
    }

    pub(super) fn has_user(&self) -> bool {
        self.model.has_user()
    }

    pub(super) fn start(
        &mut self,
        word: Lexeme<'_>,
        missing: usize,
        end: usize,
        corrected: bool,
    ) -> (History, Scores, Scores) {
        let word_score = WordScore::new(word);
        let (history, scores) = self.step(
            History {
                start: self.field.start.start,
                ..History::default()
            },
            &word_score,
            missing,
            end,
            corrected,
        );
        let mut adjustment = history
            .start_adjustment(
                self.model
                    .config
                    .statistical_scoring
                    .sentence_start_reward_limit_bits,
            )
            .unwrap_or_default();
        if (!self.field.base.is_empty()
            || !self.field.user.is_empty()
            || !self.field.app.is_empty())
            && word.personal.is_none()
            && !word.verbatim
        {
            let priors = *word_score.unigram.get_or_init(|| self.model.unigram(word));
            let mixed = self.field_probabilities(priors, word.ids);
            let cost = completion_cost(self.model.config.spelling_scoring, missing);
            adjustment.base = probability_bits(mixed.base) - cost - scores.base;
            adjustment.personalized =
                probability_bits(mixed.personalized) - cost - scores.personalized;
        }
        (history, scores, adjustment)
    }

    fn field_probabilities(&mut self, mut priors: Scores, ids: WordIds) -> Scores {
        let config = self.model.config.statistical_scoring;
        if !self.field.base.is_empty() {
            let mut mixed = Scores::default();
            let mut penalized = false;
            for index in 0..self.field.base.len() {
                let row = &self.field.base[index];
                let (history, weight) = (row.history.base, row.weight);
                let probability = self.base_probabilities(priors, history, ids.base);
                penalized |= probability.base < priors.base
                    || probability.personalized < priors.personalized;
                mixed.base += weight * probability.base;
                mixed.personalized += weight * probability.personalized;
            }
            // Preserve intentional backoff penalties, while keeping neutral
            // histories from becoming negative through accumulated rounding.
            priors = Scores {
                base: if penalized { 0.0 } else { priors.base }.max(mixed.base.min(1.0)),
                personalized: if penalized { 0.0 } else { priors.personalized }
                    .max(mixed.personalized.min(1.0)),
            };
        }
        if let Some(user) = self.model.user.filter(|_| !self.field.user.is_empty()) {
            let mut mixed = 0.0;
            for row in &self.field.user {
                let mut probability = priors.personalized;
                for (observed, mass) in
                    continuations(&mut self.contexts.user, user, row.history.user, ids.user)
                {
                    probability = boost_user_gram(probability, observed, mass, config);
                }
                mixed += row.weight * probability;
            }
            // User components are boosts; rounding in normalized weights must
            // not turn an otherwise neutral user mixture into a penalty.
            priors.personalized = priors.personalized.max(mixed.min(1.0));
        }
        if let Some(app) = self.model.app.filter(|_| !self.field.app.is_empty()) {
            let mut mixed = 0.0;
            for row in &self.field.app {
                let prior = priors.personalized;
                let mut probability = prior;
                for (observed, mass) in
                    continuations(&mut self.contexts.app, app, row.history.app, ids.app)
                {
                    probability = probability.max(boost_app_gram(prior, observed, mass, config));
                }
                mixed += row.weight * probability;
            }
            priors.personalized = priors.personalized.max(mixed.min(1.0));
        }
        priors
    }

    pub(super) fn step(
        &mut self,
        previous: History,
        word_score: &WordScore<'_>,
        missing: usize,
        end: usize,
        corrected: bool,
    ) -> (History, Scores) {
        let word = word_score.word;
        let language = word.language;
        if word.verbatim {
            let score = verbatim_score(word.text.chars().count());
            return (
                History {
                    last: Some(language),
                    ..History::default()
                },
                Scores {
                    base: score,
                    personalized: score,
                },
            );
        }
        if let Some(pinned) = word.personal {
            let word_cost = (20.0 - 1.05 * 10_000_f64.ln()) / std::f64::consts::LN_2;
            let spelling_cost = if missing == 0 {
                0.0
            } else {
                completion_cost(self.model.config.spelling_scoring, missing)
            };
            let score = -word_cost - spelling_cost + f64::from(pinned);
            return (
                History {
                    last: Some(language),
                    ..History::default()
                },
                Scores {
                    base: score,
                    personalized: score,
                },
            );
        }
        let mut priors = *word_score.unigram.get_or_init(|| self.model.unigram(word));
        priors = self.base_probabilities(priors, previous.base, word.ids.base);
        if let Some(user) = self.model.user {
            for (observed, mass) in
                continuations(&mut self.contexts.user, user, previous.user, word.ids.user)
            {
                priors.personalized = boost_user_gram(
                    priors.personalized,
                    observed,
                    mass,
                    self.model.config.statistical_scoring,
                );
            }
        }
        if let Some(app) = self.model.app {
            let prior = priors.personalized;
            for (observed, mass) in
                continuations(&mut self.contexts.app, app, previous.app, word.ids.app)
            {
                // Orders compete against the same prior instead of stacking app boosts.
                priors.personalized = priors.personalized.max(boost_app_gram(
                    prior,
                    observed,
                    mass,
                    self.model.config.statistical_scoring,
                ));
            }
        }
        let cost = if missing > 0 {
            completion_cost(self.model.config.spelling_scoring, missing)
        } else {
            0.0
        };
        let mut next = self.model.extend_history(previous, language, word.ids);
        if let Some(start) = next.start.as_mut() {
            *start = self.advance_start(*start, word.ids.base);
            start.maxima = self
                .start_maxima
                .get(&StartSpan {
                    end,
                    completion: missing > 0,
                    corrected,
                })
                .copied()
                .unwrap_or_default();
        }
        (
            next,
            Scores {
                base: probability_bits(priors.base) - cost,
                personalized: probability_bits(priors.personalized) - cost,
            },
        )
    }

    fn base_probabilities(
        &mut self,
        priors: Scores,
        history: HistoryIds,
        next: Option<WordId>,
    ) -> Scores {
        let config = self.model.config.statistical_scoring;
        if let Some(scores) = best_base_gram_probabilities(
            &mut self.contexts.base,
            self.model.base,
            history,
            next,
            priors,
            config,
        ) {
            return scores;
        }
        let (Some(grams), Some(next), Some(key)) =
            (self.model.base.grams, next, context_keys(history).next())
        else {
            return priors;
        };
        // Missing higher orders alone are too sparse to penalize: a matching
        // bigram above always wins. Only the last-word history gates backoff.
        let mass = prepare_context(&mut self.contexts.base, grams, key).mass;
        let incoming = self.model.base_incoming[next.0 as usize];
        let penalty = unseen_base_penalty(mass, incoming, config);
        let alpha = (-penalty).exp2();
        Scores {
            base: priors.base * alpha,
            personalized: priors.personalized * alpha,
        }
    }
}

impl Drop for ScoreSession<'_, '_> {
    fn drop(&mut self) {
        let ContextCaches { base, user, app } = std::mem::take(&mut self.contexts);
        for (cache, rows) in [
            (&*self.model.base_contexts, base),
            (&*self.model.user_contexts, user),
            (&self.model.app_contexts, app),
        ] {
            if let Ok(mut cached) = cache.try_lock()
                && cached.is_none()
            {
                *cached = Some(rows);
            }
        }
    }
}

fn completion_cost(config: SpellingScoringConfig, missing: usize) -> f64 {
    if missing == 0 {
        0.0
    } else {
        config.completion_base_cost_bits
            + config.completion_missing_letter_cost_bits * missing as f64
    }
}

fn probability_bits(probability: f64) -> f64 {
    // Known zero-count words remain selectable with a finite score.
    probability.max(f64::MIN_POSITIVE).log2()
}

fn reward_base_gram(prior: f64, gram: BaseGram, config: StatisticalScoringConfig) -> f64 {
    let prior_bits = probability_bits(prior);
    let lift = probability_bits(gram.count / gram.mass) - prior_bits;
    let confidence = gram.count / (gram.count + config.base_word_gram_confidence_count);
    let discount = if gram.order == 2 {
        config.base_word_gram_backoff_discount
    } else {
        1.0
    };
    let bonus = lift.clamp(0.0, config.base_word_gram_reward_cap_bits) * confidence * discount;
    if bonus == 0.0 {
        prior
    } else {
        // Keep exact zero-count words finite using the same floor as their base
        // log score. A reward cannot make an edge's log probability positive.
        (prior_bits + bonus).exp2().min(1.0)
    }
}

fn unseen_base_penalty(mass: f64, incoming: f64, config: StatisticalScoringConfig) -> f64 {
    let support = mass.min(incoming);
    config.base_word_gram_backoff_penalty_cap_bits
        * (support - config.base_word_gram_backoff_minimum_count).max(0.0)
        / (support + config.base_word_gram_backoff_confidence_count)
}

fn start_reward(count: u64, maximum: u64, reward_limit: f64) -> f64 {
    if maximum == 0 {
        return 0.0;
    }
    let x = (count as f64 / maximum as f64).min(1.0);
    // Smoothstep joins the zero and full-reward plateaus with zero slope.
    reward_limit * x * x * (3.0 - 2.0 * x)
}

fn boost(prior: f64, probability: f64, weight: f64) -> f64 {
    prior + weight * (probability - prior).max(0.0)
}

fn boost_user_unigram(
    prior: f64,
    user: Corpus<'_>,
    count: f64,
    config: StatisticalScoringConfig,
) -> f64 {
    let weight = config.user_unigram_boost_weight_limit * user.total_count
        / (user.total_count + config.user_unigram_prior_count);
    boost(prior, user.frequency(count), weight)
}

fn boost_user_gram(prior: f64, count: f64, mass: f64, config: StatisticalScoringConfig) -> f64 {
    boost(
        prior,
        count / mass,
        gram_weight(
            mass,
            config.user_word_gram_prior_count,
            config.word_gram_interpolation_weight_limit,
        ),
    )
}

fn boost_app_gram(prior: f64, count: f64, mass: f64, config: StatisticalScoringConfig) -> f64 {
    boost(
        prior,
        count / mass,
        gram_weight(
            mass,
            config.app_word_gram_prior_count,
            config.app_word_gram_weight_limit,
        ),
    )
}

fn gram_weight(mass: f64, prior_mass: f64, weight_limit: f64) -> f64 {
    (mass / (mass + prior_mass)).min(weight_limit)
}

fn continuations<'cache, 'data>(
    cache: &'cache mut ContextCache<'data>,
    corpus: Corpus<'data>,
    history: HistoryIds,
    id: Option<WordId>,
) -> impl Iterator<Item = (f64, f64)> + 'cache
where
    'data: 'cache,
{
    corpus
        .grams
        .into_iter()
        .flat_map(move |grams| context_keys(history).map(move |key| (grams, key)))
        .filter_map(move |(grams, key)| {
            let row = prepare_context(cache, grams, key);
            if row.mass == 0.0 {
                return None;
            }
            let count = id.and_then(|id| row.context.count(id)).unwrap_or(0) as f64;
            Some((count, row.mass))
        })
}

fn best_base_gram_probabilities<'data>(
    cache: &mut ContextCache<'data>,
    corpus: Corpus<'data>,
    history: HistoryIds,
    id: Option<WordId>,
    priors: Scores,
    config: StatisticalScoringConfig,
) -> Option<Scores> {
    let grams = corpus.grams?;
    let id = id?;
    // Compare both orders against the original priors without stacking rewards.
    // Higher stored orders do not change the ceiling or the bigram discount.
    let history = HistoryIds {
        len: history.len.min(2),
        ..history
    };
    let mut best = None;
    for key in context_keys(history) {
        let row = prepare_context(cache, grams, key);
        if let Some(count) = row.context.count(id).filter(|&count| count > 0) {
            let gram = BaseGram {
                count: count as f64,
                mass: row.mass,
                order: key.len + 1,
            };
            // A matched zero-reward record remains evidence against applying
            // the separate unseen-transition penalty.
            let scores = best.get_or_insert(priors);
            scores.base = scores.base.max(reward_base_gram(priors.base, gram, config));
            scores.personalized =
                scores
                    .personalized
                    .max(reward_base_gram(priors.personalized, gram, config));
        }
    }
    best
}

fn context_keys(history: HistoryIds) -> impl DoubleEndedIterator<Item = ContextKey> {
    (1..=history.len).map(move |len| {
        let mut ids = [WordId(0); HISTORY_WORDS];
        for (destination, &source) in ids.iter_mut().zip(history.ids[..len].iter().rev()) {
            *destination = source;
        }
        ContextKey { ids, len }
    })
}

fn completion_continuations<'data>(
    cache: &mut ContextCache<'data>,
    grams: Option<&'data GramModel>,
    histories: impl Iterator<Item = HistoryIds>,
) -> Continuations {
    let mut continuations = Continuations::default();
    let Some(grams) = grams else {
        return continuations;
    };
    let keys: HashSet<_, BuildHasherDefault<IdHasher>> = histories.flat_map(context_keys).collect();
    for key in keys {
        let row = prepare_context(cache, grams, key);
        if row.mass > 0.0 {
            for (word, count) in row.context.continuations() {
                let fraction = count as f64 / row.mass;
                continuations
                    .entry(word)
                    .and_modify(|largest| *largest = largest.max(fraction))
                    .or_insert(fraction);
            }
        }
    }
    continuations
}

fn prepare_context<'cache, 'data>(
    cache: &'cache mut ContextCache<'data>,
    grams: &'data GramModel,
    key: ContextKey,
) -> &'cache Prepared<'data> {
    if cache.len() >= CONTEXT_CACHE_CAPACITY && !cache.contains_key(&key) {
        cache.clear();
    }
    cache.entry(key).or_insert_with(|| {
        let context = grams.context(&key.ids[..key.len]);
        let mass = context.continuations().map(|(_, count)| count as f64).sum();
        Prepared { context, mass }
    })
}

#[cfg(test)]
mod tests {
    use super::{
        BaseGram, Corpus, History, HistoryIds, Scores, StartCounts, StartHistory,
        best_base_gram_probabilities, boost_user_gram, boost_user_unigram, probability_bits,
        reward_base_gram, start_reward,
    };
    use crate::resources::EngineConfig;
    use si_gram::GramBuilder;
    use si_lexicon::{Lexicon, WordId};

    #[test]
    fn base_and_personalized_priors_can_choose_different_gram_orders() {
        let lexicon = Lexicon::new();
        let [first, last, next, other] = [0, 1, 2, 3].map(WordId);
        let mut grams = GramBuilder::new();
        grams.add(&[last, next], 500).unwrap();
        grams.add(&[last, other], 99_500).unwrap();
        grams.add(&[first, last, next], 2).unwrap();
        let grams = grams.finish().unwrap();
        let corpus = Corpus {
            lexicon: &lexicon,
            grams: Some(&grams),
            history_limit: 3,
            total_count: 1.0,
        };
        let config = EngineConfig::default().statistical_scoring;
        let history = HistoryIds::default()
            .with_word(Some(first), 3)
            .with_word(Some(last), 3);
        let priors = Scores {
            base: 0.001,
            personalized: 0.1,
        };
        let result = best_base_gram_probabilities(
            &mut Default::default(),
            corpus,
            history,
            Some(next),
            priors,
            config,
        )
        .unwrap();
        let base_gain = probability_bits(result.base) - priors.base.log2();
        let personal_gain = probability_bits(result.personalized) - priors.personalized.log2();
        let bigram_gain = 5.0_f64.log2() * 500.0 / 510.0 * 0.7;
        let trigram_gain = 10.0_f64.log2() * 2.0 / 12.0;
        assert!((base_gain - bigram_gain).abs() < 1e-12);
        assert!((personal_gain - trigram_gain).abs() < 1e-12);
    }

    #[test]
    fn configured_statistical_priors_and_caps_control_their_probability_components() {
        let original = EngineConfig::default().statistical_scoring;
        let mut custom = original;
        let prior = 0.01;
        let gram = BaseGram {
            count: 16.0,
            mass: 32.0,
            order: 3,
        };
        let baseline = reward_base_gram(prior, gram, original);
        custom.base_word_gram_confidence_count = 20.0;
        assert!(reward_base_gram(prior, gram, custom) < baseline);
        custom = original;
        custom.base_word_gram_reward_cap_bits = 1.0;
        assert!(reward_base_gram(prior, gram, custom) < baseline);
        custom.base_word_gram_reward_cap_bits = 0.0;
        assert_eq!(reward_base_gram(prior, gram, custom), prior);
        custom = original;
        custom.base_word_gram_backoff_discount = 0.0;
        assert_eq!(
            reward_base_gram(prior, BaseGram { order: 2, ..gram }, custom),
            prior
        );
        assert_eq!(reward_base_gram(prior, gram, custom), baseline);
        let baseline = boost_user_gram(prior, 16.0, 32.0, original);
        custom = original;
        custom.user_word_gram_prior_count = 64.0;
        assert!(boost_user_gram(prior, 16.0, 32.0, custom) < baseline);
        custom = original;
        custom.word_gram_interpolation_weight_limit = 0.0;
        assert_eq!(boost_user_gram(prior, 16.0, 32.0, custom), prior);

        let lexicon = Lexicon::new();
        let corpus = Corpus {
            lexicon: &lexicon,
            grams: None,
            history_limit: 3,
            total_count: 32.0,
        };
        let baseline = boost_user_unigram(prior, corpus, 16.0, original);
        custom = original;
        custom.user_unigram_prior_count = 64.0;
        assert!(boost_user_unigram(prior, corpus, 16.0, custom) < baseline);
        custom = original;
        custom.user_unigram_boost_weight_limit = 0.0;
        assert_eq!(boost_user_unigram(prior, corpus, 16.0, custom), prior);
    }

    #[test]
    fn base_gram_rewards_cap_lift_before_joint_count_confidence_and_backoff() {
        let config = EngineConfig::default().statistical_scoring;
        let prior = 1.0 / 1_024.0;
        for count in [1.0, 10.0, 100.0] {
            let gram = BaseGram {
                count,
                mass: count,
                order: 3,
            };
            let gain =
                |gram| probability_bits(reward_base_gram(prior, gram, config)) - prior.log2();
            let expected = 8.0 * count / (count + 10.0);
            assert!((gain(gram) - expected).abs() < 1e-12);
            assert!((gain(BaseGram { order: 2, ..gram }) - expected * 0.7).abs() < 1e-12);
        }
        let weak = BaseGram {
            count: 1.0,
            mass: 10_000.0,
            order: 3,
        };
        assert_eq!(reward_base_gram(prior, weak, config), prior);
        for prior in [0.0, f64::MIN_POSITIVE, 0.1, 0.9, 1.0] {
            let gram = BaseGram {
                count: 100.0,
                mass: 200.0,
                order: 3,
            };
            let result = reward_base_gram(prior, gram, config);
            assert!(result >= prior && result <= prior.max(0.5));
            assert!(probability_bits(result).is_finite());
        }
    }

    #[test]
    fn strong_collocations_remain_distinct_above_five_bits_with_bounded_confidence() {
        let config = EngineConfig::default().statistical_scoring;
        let prior = 1.0 / 1_024.0;
        for count in [2.0, 500.0] {
            for order in [2, 3] {
                let gain = |lift: f64| {
                    let gram = BaseGram {
                        count,
                        mass: count / (prior * lift.exp2()),
                        order,
                    };
                    probability_bits(reward_base_gram(prior, gram, config)) - prior.log2()
                };
                assert!(gain(5.0) < gain(6.0));
                assert!(gain(6.0) < gain(7.0));
                assert!(gain(7.0) < gain(8.0));
                assert!((gain(8.0) - gain(10.0)).abs() < 1e-12);
                let discount = if order == 2 { 0.7 } else { 1.0 };
                assert!((gain(8.0) - 8.0 * count / (count + 10.0) * discount).abs() < 1e-12);
            }
        }
    }

    #[test]
    fn sentence_start_adjustments_and_pruning_bounds_share_the_configured_limit() {
        let history = History {
            start: Some(StartHistory {
                history: HistoryIds::default(),
                remaining: 1,
                counts: StartCounts([50, 0, 0, 0]),
                maxima: StartCounts([100, 0, 0, 0]),
            }),
            ..History::default()
        };
        for limit in [0.0, 2.5, 8.0] {
            assert_eq!(history.start_adjustment(limit).unwrap().base, limit / 2.0);
            assert_eq!(history.context_upper(Scores::default(), limit).base, limit);
            assert_eq!(start_reward(100, 100, limit), limit);
        }
    }

    #[test]
    fn sentence_start_reward_uses_relative_probability_and_scales_with_the_pool() {
        assert_eq!(start_reward(0, 0, 2.0), 0.0);
        assert_eq!(start_reward(0, 100, 2.0), 0.0);
        let mut previous = -1.0;
        for (count, expected) in [
            (0, 0.0),
            (1, 0.000596),
            (25, 0.3125),
            (50, 1.0),
            (75, 1.6875),
            (100, 2.0),
        ] {
            let reward = start_reward(count, 100, 2.0);
            assert!((reward - expected).abs() < 1e-12);
            assert!(reward > previous && reward <= 2.0);
            assert_eq!(reward, start_reward(count * 7, 700, 2.0));
            previous = reward;
        }
        assert_eq!(start_reward(u64::MAX, u64::MAX, 2.0), 2.0);
        assert_eq!(start_reward(101, 100, 2.0), 2.0);
    }
}

#[cfg(test)]
mod bounds_tests;
