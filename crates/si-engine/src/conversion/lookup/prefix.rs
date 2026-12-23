//! Memoize dictionary transitions shared by exact and corrected spellings.
//! Keys identify immutable row ranges, not input buffers or client state.

use std::sync::{Mutex, MutexGuard};

use super::table::Slice;
use crate::conversion::cache::Memo;

const PREFIX_CACHE_CAPACITY: usize = 8_192;
const MIN_CACHED_ROWS: usize = 32;

#[derive(Clone, Copy, Eq, Hash, PartialEq)]
struct Key {
    start: usize,
    count: usize,
    depth: usize,
    byte: u8,
}

pub(super) struct PrefixCache(Mutex<Memo<Key, (usize, usize)>>);

impl Default for PrefixCache {
    fn default() -> Self {
        Self(Mutex::new(Memo::new(PREFIX_CACHE_CAPACITY)))
    }
}

pub(super) struct Prefixes<'cache, 'rows, 'data> {
    dictionary: Slice<'rows, 'data>,
    cache: Option<MutexGuard<'cache, Memo<Key, (usize, usize)>>>,
}

impl PrefixCache {
    pub(super) fn trim(&self) {
        if let Ok(mut cache) = self.0.try_lock() {
            *cache = Memo::new(PREFIX_CACHE_CAPACITY);
        }
    }

    pub(super) fn query<'cache, 'rows, 'data>(
        &'cache self,
        dictionary: Slice<'rows, 'data>,
    ) -> Prefixes<'cache, 'rows, 'data> {
        Prefixes {
            dictionary,
            cache: self.0.try_lock().ok(),
        }
    }
}

impl<'rows, 'data> Prefixes<'_, 'rows, 'data> {
    pub(super) fn matching(
        &mut self,
        rows: Slice<'rows, 'data>,
        depth: usize,
        byte: u8,
    ) -> Slice<'rows, 'data> {
        if rows.is_empty() {
            return rows;
        }
        // Tiny ranges are cheaper to search directly than to hash and cache.
        if rows.len() < MIN_CACHED_ROWS || self.cache.is_none() {
            let lower = rows.partition(|key| key.get(depth).is_none_or(|&key| key < byte));
            let tail = rows.sub(lower..rows.len());
            let upper = tail.partition(|key| key.get(depth) == Some(&byte));
            return tail.sub(0..upper);
        }
        // Every caller supplies a subslice of this dictionary. These offsets
        // stay valid for the cache's entire immutable resource lifetime.
        let start = rows.offset_in(self.dictionary);
        let key = Key {
            start,
            count: rows.len(),
            depth,
            byte,
        };
        if let Some(&(start, end)) = self.cache.as_ref().and_then(|cache| cache.get(&key)) {
            return self.dictionary.sub(start..end);
        }
        let lower = rows.partition(|key| key.get(depth).is_none_or(|&key| key < byte));
        let tail = rows.sub(lower..rows.len());
        let upper = tail.partition(|key| key.get(depth) == Some(&byte));
        if let Some(cache) = &mut self.cache {
            cache.insert(key, (start + lower, start + lower + upper));
        }
        tail.sub(0..upper)
    }
}
