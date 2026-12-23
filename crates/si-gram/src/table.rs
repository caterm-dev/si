pub(crate) mod counts;
mod directory;
mod runtime;

use crate::{BuildError, Context};
use counts::{Counts, View};
use directory::Directory;
use std::collections::HashMap;

pub(crate) struct Table<const N: usize> {
    directory: Directory,
    hot: Option<Box<runtime::HotRows>>,
    pub(crate) next: si_runtime::Array<u32>,
    pub(crate) counts: Counts,
    pub(crate) groups: usize,
    pub(crate) history_max: u32,
    pub(crate) next_max: u32,
}

impl<const N: usize> Table<N> {
    pub(crate) fn len(&self) -> usize {
        self.next.len()
    }

    pub(crate) fn max_word_ordinal(&self) -> Option<u32> {
        (!self.next.is_empty()).then_some(self.history_max.max(self.next_max))
    }

    pub(crate) fn into_counts(self) -> HashMap<[u32; N], u64> {
        self.entries().collect()
    }

    pub(crate) fn from_counts(counts: HashMap<[u32; N], u64>) -> Result<Self, BuildError> {
        u32::try_from(counts.len()).map_err(|_| BuildError::CapacityExceeded)?;
        let mut rows: Vec<_> = counts.into_iter().collect();
        rows.sort_unstable_by_key(|&(key, _)| key);
        let (keys, counts) = rows.into_iter().unzip();
        Self::from_sorted(keys, counts)
    }

    pub(crate) fn from_sorted(keys: Vec<[u32; N]>, counts: Vec<u64>) -> Result<Self, BuildError> {
        let mut histories = Vec::new();
        let mut ends = Vec::new();
        let mut next = Vec::with_capacity(keys.len());
        let mut previous = None;
        for key in keys {
            if previous.is_none_or(|p: [u32; N]| p[..N - 1] != key[..N - 1]) {
                if previous.is_some() {
                    ends.push(next.len() as u32);
                }
                histories.extend_from_slice(&key[..N - 1]);
            }
            next.push(key[N - 1]);
            previous = Some(key);
        }
        if previous.is_some() {
            ends.push(next.len() as u32);
        }
        Self::from_grouped(histories, ends, next, Counts::from_values(&counts))
    }

    pub(crate) fn from_grouped(
        histories: Vec<u32>,
        ends: Vec<u32>,
        next: Vec<u32>,
        counts: Counts,
    ) -> Result<Self, BuildError> {
        let groups = ends.len();
        let history_max = histories.iter().copied().max().unwrap_or(0);
        let next_max = next.iter().copied().max().unwrap_or(0);
        let directory = Directory::build(&histories, N - 1, ends)?;
        Ok(Self {
            directory,
            hot: None,
            next: next.into(),
            counts,
            groups,
            history_max,
            next_max,
        })
    }

    pub(crate) fn prune(&mut self, min_count: u64) -> Result<usize, BuildError> {
        let len = self.len();
        if !self.entries().any(|(_, count)| count < min_count) {
            return Ok(0);
        }
        let next = Self::from_counts(
            self.entries()
                .filter(|&(_, count)| count >= min_count)
                .collect(),
        )?;
        let removed = len - next.len();
        *self = next;
        Ok(removed)
    }

    pub(crate) fn count(&self, key: [u32; N]) -> Option<u64> {
        self.context(&key[..N - 1]).count(crate::WordId(key[N - 1]))
    }

    pub(crate) fn context(&self, history: &[u32]) -> Context<'_> {
        let range = self.directory.range(history);
        if !range.is_empty()
            && let Some(hot) = &self.hot
            && let Some(view) = hot.context(&range)
        {
            return view;
        }
        Context {
            next: &self.next[range.clone()],
            counts: View {
                counts: &self.counts,
                start: range.start,
            },
        }
    }

    pub(crate) fn groups(&self) -> impl Iterator<Item = ([u32; 4], std::ops::Range<usize>)> + '_ {
        let mut cursor = 0;
        std::iter::from_fn(move || self.directory.next_group(&mut cursor))
    }

    pub(crate) fn entries(&self) -> Entries<'_, N> {
        Entries {
            table: self,
            cursor: 0,
            position: 0,
            end: 0,
            history: [0; 4],
            remaining: self.len(),
        }
    }
}

#[derive(Clone)]
pub(crate) struct Entries<'a, const N: usize> {
    table: &'a Table<N>,
    cursor: usize,
    position: usize,
    end: usize,
    history: [u32; 4],
    remaining: usize,
}
impl<const N: usize> Iterator for Entries<'_, N> {
    type Item = ([u32; N], u64);
    fn next(&mut self) -> Option<Self::Item> {
        if self.remaining == 0 {
            return None;
        }
        if self.position == self.end {
            let (history, range) = self.table.directory.next_group(&mut self.cursor)?;
            self.history = history;
            self.position = range.start;
            self.end = range.end;
        }
        let mut key = [0; N];
        key[..N - 1].copy_from_slice(&self.history[..N - 1]);
        key[N - 1] = self.table.next[self.position];
        let count = self.table.counts.get(self.position);
        self.position += 1;
        self.remaining -= 1;
        Some((key, count))
    }
    fn size_hint(&self) -> (usize, Option<usize>) {
        (self.remaining, Some(self.remaining))
    }
}
impl<const N: usize> ExactSizeIterator for Entries<'_, N> {}
