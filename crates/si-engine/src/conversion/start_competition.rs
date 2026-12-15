//! Request-local maxima for competing sentence openings, before lexical beam pruning.

use super::cache::IdHasher;
use std::collections::HashMap;
use std::hash::BuildHasherDefault;

use super::input::Input;
use super::lookup::{CorrectionBudget, Lookup, Match};
use super::query::RequestLookup;
use super::scoring::{ScoreSession, StartCounts, StartHistory, StartSpan};
use super::{EnabledLanguages, Language, MAX_OUTPUT_BYTES};

const MAX_STATES: usize = 8_192;
const MAX_TRANSITIONS: usize = 65_536;

#[derive(Clone, Copy, Eq, Hash, PartialEq)]
struct State {
    opening: StartHistory,
    last: Option<Language>,
    mask: usize,
    corrected: bool,
    abbreviated: bool,
}

#[derive(Clone, Copy, PartialEq)]
struct EdgeKey {
    row: Option<usize>,
    end: usize,
    missing: usize,
    language: Language,
    corrected: bool,
    abbreviated: bool,
    terminal: bool,
}

impl EdgeKey {
    fn new(edge: Match<'_>, limit: usize) -> Self {
        Self {
            row: edge.row,
            end: edge.end,
            missing: edge.missing,
            language: edge.word.language,
            corrected: edge.correction_cost > 0.0,
            abbreviated: edge.is_abbreviated(),
            terminal: edge.end >= limit,
        }
    }
}

/// After the final boundary order, lexical word IDs no longer affect opening
/// counts. One shortest output per equivalent continuation preserves reachability
/// and all per-order maxima without expanding every homophone. Observed final
/// grams are still visited independently to retain their own counts.
fn continuation_indices(edges: &[Match<'_>]) -> Vec<usize> {
    let mut groups = HashMap::new();
    for (index, edge) in edges.iter().enumerate() {
        let key = (
            edge.end,
            edge.missing > 0,
            edge.word.language,
            edge.correction_cost > 0.0,
            edge.is_abbreviated(),
        );
        let best = groups.entry(key).or_insert(index);
        if edge.word.text.len() < edges[*best].word.text.len() {
            *best = index;
        }
    }
    let mut indices: Vec<_> = groups.into_values().collect();
    indices.sort_unstable();
    indices
}

/// A completed column is a commutative max/min transfer function. Reuse is
/// allowed only when every incoming state and ordered lexical edge is equal,
/// and applying it cannot encounter either traversal cutoff.
pub(super) struct ColumnEffect {
    incoming: Vec<(State, usize)>,
    edges: Vec<EdgeKey>,
    next: Vec<((usize, State), usize)>,
    next_index: HashMap<(usize, State), usize, BuildHasherDefault<IdHasher>>,
    maxima: HashMap<StartSpan, StartCounts>,
    transitions: usize,
}

impl ColumnEffect {
    fn capture(
        incoming: &HashMap<State, usize>,
        edges: &[Match<'_>],
        limit: usize,
    ) -> Option<Self> {
        // Terminal completion sets usually change on the next key. Avoid
        // retaining expensive columns dominated by that unstable view.
        if edges.iter().filter(|edge| edge.end >= limit).count() > edges.len() / 2
            || incoming.len() * edges.len() < 32
        {
            return None;
        }
        if incoming.len() * (std::mem::size_of::<State>() + 16)
            + edges.len() * std::mem::size_of::<EdgeKey>()
            > 512 * 1024
        {
            return None;
        }
        Some(Self {
            incoming: incoming.iter().map(|(&key, &bytes)| (key, bytes)).collect(),
            edges: edges
                .iter()
                .copied()
                .map(|edge| EdgeKey::new(edge, limit))
                .collect(),
            next: Vec::new(),
            next_index: HashMap::default(),
            maxima: HashMap::new(),
            transitions: 0,
        })
    }

    #[allow(clippy::too_many_arguments)]
    fn replay(
        &self,
        incoming: &HashMap<State, usize>,
        edges: &[Match<'_>],
        limit: usize,
        states: &mut [HashMap<State, usize>],
        maxima: &mut HashMap<StartSpan, StartCounts>,
        state_count: &mut usize,
        transitions: &mut usize,
    ) -> bool {
        if incoming.len() != self.incoming.len()
            || edges.len() != self.edges.len()
            || self.incoming.iter().zip(incoming.iter()).any(
                |((state, bytes), (current, current_bytes))| {
                    state != current || bytes != current_bytes
                },
            )
            || self
                .edges
                .iter()
                .zip(edges)
                .any(|(key, &edge)| *key != EdgeKey::new(edge, limit))
            || transitions.saturating_add(self.transitions) > MAX_TRANSITIONS
        {
            return false;
        }
        let added = self
            .next
            .iter()
            .filter(|((end, state), _)| !states[*end].contains_key(state))
            .count();
        if state_count.saturating_add(added) > MAX_STATES {
            return false;
        }
        *state_count += added;
        *transitions += self.transitions;
        for &((end, state), bytes) in &self.next {
            states[end]
                .entry(state)
                .and_modify(|old| *old = (*old).min(bytes))
                .or_insert(bytes);
        }
        for (&span, &count) in &self.maxima {
            maxima.entry(span).or_default().include(count);
        }
        true
    }

    pub(super) fn retained_bytes(&self) -> usize {
        256 + self.incoming.capacity() * std::mem::size_of::<(State, usize)>()
            + self.edges.capacity() * std::mem::size_of::<EdgeKey>()
            + self.next.capacity() * std::mem::size_of::<((usize, State), usize)>()
            + self.next_index.capacity() * (std::mem::size_of::<((usize, State), usize)>() + 16)
            + self.maxima.capacity() * (std::mem::size_of::<(StartSpan, StartCounts)>() + 16)
    }
}

/// Compare enabled dictionary paths over the same consumed source span. The
/// shared global probability denominator cancels within each boundary order,
/// leaving count / maximum count. Retain each order independently.
/// If the bounded traversal cannot finish, disable opening rewards for the
/// unfinished spans instead of using a partial maximum. Earlier completed
/// spans remain valid even when a pending suffix exceeds the traversal budget.
pub(super) fn prepare<'data>(
    input: &Input<'_>,
    limit: usize,
    languages: EnabledLanguages,
    lookup: &mut RequestLookup<'_, 'data>,
    personal: &Lookup<'_>,
    scoring: &mut ScoreSession<'_, '_>,
    mut correction: bool,
) -> HashMap<StartSpan, StartCounts> {
    let Some(opening) = scoring.initial_start() else {
        return HashMap::new();
    };
    let enabled = || {
        Language::ALL
            .into_iter()
            .filter(|language| language.enabled(languages))
    };
    if correction {
        for language in enabled() {
            lookup.visit(language, input, 0, input.len(), |edge| {
                if language == Language::English && edge.end == input.len() && edge.missing == 0 {
                    correction = false;
                }
            });
            personal.visit(language, input, 0, input.len(), |edge| {
                if edge.end == input.len() && edge.missing == 0 {
                    correction = false;
                }
            });
        }
    }
    let suffixes = if correction {
        lookup.correction_suffixes(input)
    } else {
        std::sync::Arc::from([])
    };
    let mut correction_budget = CorrectionBudget::default();
    let mut states: Vec<HashMap<State, usize>> = (0..=limit).map(|_| HashMap::new()).collect();
    states[0].insert(
        State {
            opening,
            last: None,
            mask: 0,
            corrected: false,
            abbreviated: false,
        },
        0,
    );
    let mut maxima = HashMap::<StartSpan, StartCounts>::new();
    let mut state_count = 1;
    let mut transitions = 0;
    let mut cutoff = None;
    for start in 0..=limit {
        if lookup.is_cancelled() {
            return HashMap::new();
        }
        if cutoff.is_some_and(|end| start >= end) {
            break;
        }
        let incoming = std::mem::take(&mut states[start]);
        if incoming.is_empty() || (start == limit && start != 0) {
            continue;
        }
        let mut edges = Vec::new();
        let mut overflow = false;
        let mut emit = |edge: Match<'data>| {
            if edges.len() >= MAX_TRANSITIONS {
                overflow = true;
            } else {
                edges.push(edge);
            }
        };
        let end_limit = if start == 0 { input.len() } else { limit };
        for language in enabled() {
            lookup.visit(language, input, start, end_limit, &mut emit);
        }
        if correction
            && incoming
                .keys()
                .any(|state| !state.corrected && !state.abbreviated && matches!(state.mask, 0 | 1))
        {
            lookup.visit_corrections(
                input,
                start,
                limit,
                &mut correction_budget,
                &suffixes,
                &mut emit,
            );
        }
        if overflow {
            maxima.retain(|span, _| span.end <= start);
            return maxima;
        }
        if let Some(column) = lookup.previous_column(start)
            && column.replay(
                &incoming,
                &edges,
                limit,
                &mut states,
                &mut maxima,
                &mut state_count,
                &mut transitions,
            )
        {
            lookup.retain_column(start, column, true);
            continue;
        }
        let mut capture = lookup
            .preparation_enabled()
            .then(|| ColumnEffect::capture(&incoming, &edges, limit))
            .flatten();
        let transitions_before = transitions;
        let mut by_word = HashMap::new();
        for (index, edge) in edges.iter().enumerate() {
            if let Some(id) = edge.word.ids.base {
                by_word.entry(id).or_insert_with(Vec::new).push(index);
            }
        }
        let continuations = continuation_indices(&edges);
        for (state, bytes) in incoming {
            if lookup.is_cancelled() {
                return HashMap::new();
            }
            let mut indices: Vec<_> = match scoring.final_start_words(state.opening) {
                Some(words) => words
                    .flat_map(|id| by_word.get(&id).into_iter().flatten().copied())
                    .collect(),
                None if state.opening.remaining == 0 => continuations.clone(),
                None => (0..edges.len()).collect(),
            };
            if state.opening.remaining == 1 && !state.opening.counts.is_empty() {
                indices.extend_from_slice(&continuations);
            }
            indices.sort_unstable();
            indices.dedup();
            for index in indices {
                let edge = &edges[index];
                transitions += 1;
                if transitions > MAX_TRANSITIONS {
                    maxima.retain(|span, _| span.end <= start);
                    return maxima;
                }
                let corrected = state.corrected || edge.correction_cost > 0.0;
                if corrected
                    && (state.corrected && edge.correction_cost > 0.0
                        || state.abbreviated
                        || !matches!(state.mask, 0 | 1)
                        || edge.word.language != Language::Chinese
                        || edge.is_abbreviated())
                {
                    continue;
                }
                let bytes = bytes
                    + edge.word.text.len()
                    + usize::from(
                        state.last.is_some()
                            && (state.last == Some(Language::English)
                                || edge.word.language == Language::English),
                    );
                if start != 0 && bytes > MAX_OUTPUT_BYTES {
                    continue;
                }
                let opening = scoring.advance_start(state.opening, edge.word.ids.base);
                let span = StartSpan {
                    end: edge.end,
                    completion: edge.missing > 0,
                    corrected,
                };
                if let Some(capture) = &mut capture {
                    capture
                        .maxima
                        .entry(span)
                        .or_default()
                        .include(opening.counts);
                }
                maxima.entry(span).or_default().include(opening.counts);
                if edge.end >= limit
                    || edge.missing > 0
                    || bytes > MAX_OUTPUT_BYTES
                    || (opening.remaining == 0 && opening.counts.is_empty())
                {
                    continue;
                }
                let next = State {
                    opening,
                    last: Some(edge.word.language),
                    mask: state.mask | edge.word.language.mask(),
                    corrected,
                    abbreviated: state.abbreviated || edge.is_abbreviated(),
                };
                if let Some(capture) = &mut capture {
                    let index = capture.next.len();
                    let index = *capture.next_index.entry((edge.end, next)).or_insert(index);
                    if index == capture.next.len() {
                        capture.next.push(((edge.end, next), bytes));
                    } else {
                        capture.next[index].1 = capture.next[index].1.min(bytes);
                    }
                }
                if transitions % 64 == 0
                    && capture
                        .as_ref()
                        .is_some_and(|capture| capture.retained_bytes() > 512 * 1024)
                {
                    capture = None;
                }
                match states[edge.end].entry(next) {
                    std::collections::hash_map::Entry::Occupied(mut entry) => {
                        *entry.get_mut() = (*entry.get()).min(bytes);
                    }
                    std::collections::hash_map::Entry::Vacant(entry) => {
                        state_count += 1;
                        if state_count > MAX_STATES {
                            cutoff = Some(cutoff.map_or(edge.end, |end: usize| end.min(edge.end)));
                            continue;
                        }
                        entry.insert(bytes);
                    }
                }
            }
        }
        if cutoff.is_none()
            && let Some(mut column) = capture
        {
            column.transitions = transitions - transitions_before;
            lookup.retain_column(start, column, false);
        }
    }
    if let Some(end) = cutoff {
        maxima.retain(|span, _| span.end <= end);
    }
    maxima
}
