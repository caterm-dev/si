//! Dense frontier-local score reuse. Semantic path insertion retains its order.
use std::collections::HashMap;
use std::hash::BuildHasherDefault;

use super::{Frontier, History, ORDINARY_FRONTIER_BEAMS, Scores};
use crate::conversion::cache::IdHasher;

pub(super) struct CompletionScores {
    groups: [Vec<usize>; ORDINARY_FRONTIER_BEAMS + 1],
    rows: Vec<(usize, History, Scores)>,
    repeated: Vec<bool>,
    generation: usize,
}

impl CompletionScores {
    pub(super) fn new(frontier: &Frontier) -> Self {
        let mut ids = HashMap::<_, usize, BuildHasherDefault<IdHasher>>::default();
        let mut counts = Vec::new();
        let mut groups: [Vec<usize>; ORDINARY_FRONTIER_BEAMS + 1] = Default::default();
        for (source, (_, beam)) in frontier.beams().enumerate() {
            for path in &beam.paths {
                let next = ids.len();
                let id = *ids
                    .entry((path.history, path.corrected))
                    .or_insert_with(|| {
                        counts.push(0);
                        next
                    });
                counts[id] += 1;
                groups[source].push(id);
            }
        }
        Self {
            groups,
            rows: vec![(0, History::default(), Scores::default()); counts.len()],
            repeated: counts.into_iter().map(|count| count > 1).collect(),
            generation: 0,
        }
    }

    pub(super) fn next_edge(&mut self) {
        self.generation += 1;
    }

    pub(super) fn get(
        &mut self,
        source: usize,
        index: usize,
        compute: impl FnOnce() -> (History, Scores),
    ) -> (History, Scores) {
        let id = self.groups[source][index];
        if !self.repeated[id] {
            return compute();
        }
        let row = &mut self.rows[id];
        if row.0 != self.generation {
            let (history, scores) = compute();
            *row = (self.generation, history, scores);
        }
        (row.1, row.2)
    }
}
