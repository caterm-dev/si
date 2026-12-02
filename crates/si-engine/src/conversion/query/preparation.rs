//! Client-owned lexical facts and completed opening-column effects. All rows
//! use checked opaque dictionary identities, never borrowed resource pointers.
use std::collections::HashMap;
use std::sync::{Arc, atomic::Ordering};

use super::{ConversionWork, Input, Language, Lookup, Match};
use crate::conversion::start_competition::ColumnEffect;

pub(in crate::conversion) const MAX_BYTES: usize = 1024 * 1024;
const FIXED_BYTES: usize = 16_384;

#[derive(Clone, Copy)]
pub(in crate::conversion) struct StoredMatch {
    pub(in crate::conversion) row: usize,
    pub(in crate::conversion) end: u16,
    pub(in crate::conversion) missing: u16,
    pub(in crate::conversion) abbreviated: bool,
}

pub(in crate::conversion) struct CachedPreparation {
    owner: Arc<()>,
    input: String,
    matches: HashMap<(Language, usize), Vec<StoredMatch>>,
    columns: Vec<Option<ColumnEffect>>,
    bytes: usize,
}

pub(super) struct Preparation<'a> {
    work: &'a ConversionWork,
    old: Option<CachedPreparation>,
    next: CachedPreparation,
    stable: usize,
}

impl<'a> Preparation<'a> {
    pub(super) fn new(
        work: &'a ConversionWork,
        owner: &Arc<()>,
        input: &Input<'_>,
    ) -> Option<Self> {
        work.cache.lexical_hits.store(0, Ordering::Relaxed);
        work.cache.opening_hits.store(0, Ordering::Relaxed);
        // Measured short/identifier traces do not repay snapshot maintenance.
        // They keep ordinary-frontier reuse and run preparation normally.
        if input.len() < 8
            || input.len() > 128
            || input.source_span(0, input.len()).len() > 4096
            || input
                .source_span(0, input.len())
                .chars()
                .any(char::is_uppercase)
        {
            if let Ok(mut cache) = work.cache.preparation.try_lock() {
                *cache = None;
            }
            work.cache.preparation_bytes.store(0, Ordering::Relaxed);
            return None;
        }
        let old = work
            .cache
            .preparation
            .try_lock()
            .ok()
            .and_then(|mut cache| cache.take())
            .filter(|cached| Arc::ptr_eq(&cached.owner, owner));
        let stable = old.as_ref().map_or(0, |cached| {
            let old = Input::new(&cached.input);
            let common = (0..input.len().min(old.len()))
                .take_while(|&i| {
                    input.source_span(i, i + 1) == old.source_span(i, i + 1)
                        && Language::ALL.iter().all(|&language| {
                            input.spelling(language)[i] == old.spelling(language)[i]
                        })
                })
                .count();
            // Neither old nor current terminal views are reusable exact spans.
            common
                .min(old.len().saturating_sub(1))
                .min(input.len().saturating_sub(1))
        });
        Some(Self {
            work,
            old,
            stable,
            next: CachedPreparation {
                owner: Arc::clone(owner),
                input: input.source_span(0, input.len()).to_owned(),
                matches: HashMap::new(),
                columns: (0..=input.len()).map(|_| None).collect(),
                bytes: FIXED_BYTES + input.source_span(0, input.len()).len(),
            },
        })
    }

    pub(super) fn restore<'data>(
        &self,
        lookup: &Lookup<'data>,
        input: &Input<'_>,
        language: Language,
        start: usize,
        limit: usize,
    ) -> Option<(usize, Vec<Match<'data>>)> {
        if limit != input.len() || self.stable <= start {
            return None;
        }
        let old = self.old.as_ref()?.matches.get(&(language, start))?;
        let mut rows = Vec::new();
        for &saved in old
            .iter()
            .filter(|row| usize::from(row.end) <= self.stable && row.missing == 0)
        {
            rows.push(lookup.restore(saved, language, input, start)?);
        }
        self.work
            .cache
            .lexical_hits
            .fetch_add(rows.len(), Ordering::Relaxed);
        Some((self.stable, rows))
    }

    pub(super) fn retain(
        &mut self,
        language: Language,
        start: usize,
        limit: usize,
        input: &Input<'_>,
        rows: &[Match<'_>],
    ) {
        if limit != input.len() || self.next.matches.contains_key(&(language, start)) {
            return;
        }
        // Only exact nonterminal spans can survive an append. Do not copy
        // the much larger terminal completion view into the client cache.
        let stable = || {
            rows.iter()
                .filter(|row| row.end < input.len() && row.missing == 0)
        };
        let count = stable().count();
        let bytes = count * std::mem::size_of::<StoredMatch>() + 128;
        if self.next.bytes.saturating_add(bytes) > MAX_BYTES {
            return;
        }
        let mut stored = Vec::with_capacity(count);
        for row in stable() {
            let (Some(identity), Ok(end), Ok(missing)) =
                (row.row, u16::try_from(row.end), u16::try_from(row.missing))
            else {
                return;
            };
            stored.push(StoredMatch {
                row: identity,
                end,
                missing,
                abbreviated: row.is_abbreviated(),
            });
        }
        self.next.bytes += bytes;
        self.next.matches.insert((language, start), stored);
    }

    pub(super) fn previous_column(&mut self, start: usize) -> Option<ColumnEffect> {
        self.old.as_mut()?.columns.get_mut(start)?.take()
    }

    pub(super) fn retain_column(&mut self, start: usize, column: ColumnEffect, hit: bool) {
        if hit {
            self.work.cache.opening_hits.fetch_add(1, Ordering::Relaxed);
        }
        let bytes = column.retained_bytes();
        if self.next.bytes.saturating_add(bytes) <= MAX_BYTES {
            self.next.bytes += bytes;
            self.next.columns[start] = Some(column);
        }
    }

    pub(super) fn finish(self) {
        if !self.work.is_cancelled()
            && let Ok(mut cached) = self.work.cache.preparation.try_lock()
        {
            self.work
                .cache
                .preparation_bytes
                .store(self.next.bytes, Ordering::Relaxed);
            *cached = Some(self.next);
        }
    }
}
