//! Client-owned, transient optimization state and cooperative request cancellation.

use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};

use super::query::CachedPreparation;
use super::search::CachedSearch;

/// One cache per input session. It retains no borrowed dictionary data, and
/// complete dependency checks guard reuse after edits or model replacement.
#[derive(Default)]
pub struct ConversionCache {
    pub(super) search: Mutex<Option<CachedSearch>>,
    pub(super) preparation: Mutex<Option<CachedPreparation>>,
    pub(super) preparation_bytes: AtomicUsize,
    pub(super) lexical_hits: AtomicUsize,
    pub(super) opening_hits: AtomicUsize,
    pub(super) reused: AtomicUsize,
    pub(super) retained: AtomicUsize,
}

impl ConversionCache {
    pub fn clear(&self) {
        if let Ok(mut preparation) = self.preparation.try_lock() {
            *preparation = None;
        }
        self.preparation_bytes.store(0, Ordering::Relaxed);
        self.lexical_hits.store(0, Ordering::Relaxed);
        self.opening_hits.store(0, Ordering::Relaxed);
        if let Ok(mut search) = self.search.try_lock() {
            *search = None;
        }
        self.reused.store(0, Ordering::Relaxed);
        self.retained.store(0, Ordering::Relaxed);
    }
    /// Restored lexical rows and replayed complete opening columns.
    pub fn preparation_statistics(&self) -> (usize, usize) {
        (
            self.lexical_hits.load(Ordering::Relaxed),
            self.opening_hits.load(Ordering::Relaxed),
        )
    }

    /// Diagnostic counters only; never contains spelling or candidate text.
    pub fn statistics(&self) -> (usize, usize) {
        (
            self.reused.load(Ordering::Relaxed),
            self.retained.load(Ordering::Relaxed) + self.preparation_bytes.load(Ordering::Relaxed),
        )
    }
}

/// Immutable requests own separate cancellation flags and share their client's
/// cache. Cancellation does not cancel a subsequent request on the same cache.
pub struct ConversionWork {
    pub(super) cache: Arc<ConversionCache>,
    cancelled: AtomicBool,
}

impl ConversionWork {
    pub fn new(cache: Arc<ConversionCache>) -> Self {
        Self {
            cache,
            cancelled: AtomicBool::new(false),
        }
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Relaxed);
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::Relaxed)
    }
}
