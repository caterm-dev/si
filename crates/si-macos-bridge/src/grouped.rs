//! Experimental grouped-key queries, isolated from the ordinary conversion ABI.
use super::{SIConversionWork, SIEngine};
use si_engine::{CandidateLanguage, EnabledLanguages, GroupedCandidate};
use std::ptr;

pub struct SIGroupedCandidates(Vec<GroupedCandidate>);

#[repr(C)]
pub struct SIGroupedCandidateView {
    text: *const u8,
    text_bytes: usize,
    spelling: *const u8,
    spelling_bytes: usize,
    language: u8,
    consumed_keys: usize,
    score_bits: f64,
    lexical_tokens: usize,
}

/// # Safety
/// The engine and optional work must be live for the call. Keys must be readable
/// for count u32 elements. Cancellation may run concurrently. Caller owns result.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_grouped_candidates(
    engine: *const SIEngine,
    keys: *const u32,
    count: usize,
    uppercase: u64,
    prefixes: bool,
    work: *const SIConversionWork,
) -> *mut SIGroupedCandidates {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return ptr::null_mut();
    };
    if keys.is_null() || count == 0 || count > 64 {
        return ptr::null_mut();
    }
    let keys = unsafe { std::slice::from_raw_parts(keys, count) };
    let work = unsafe { work.as_ref() }.map(|work| &work.0);
    Box::into_raw(Box::new(SIGroupedCandidates(
        engine.decoder.grouped_candidates_with_case(
            keys,
            uppercase,
            prefixes,
            EnabledLanguages::default(),
            work,
        ),
    )))
}

/// # Safety
/// Results must be null or live. No mutation while borrowed views exist.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_grouped_candidates_count(results: *const SIGroupedCandidates) -> usize {
    unsafe { results.as_ref() }.map_or(0, |results| results.0.len())
}

/// # Safety
/// Results must remain live while viewing or copying either UTF-8 buffer.
/// Output must be writable for one view. No offsets cross this boundary.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_grouped_candidates_get(
    results: *const SIGroupedCandidates,
    index: usize,
    output: *mut SIGroupedCandidateView,
) -> bool {
    let Some(row) = (unsafe { results.as_ref() }).and_then(|results| results.0.get(index)) else {
        return false;
    };
    if output.is_null() {
        return false;
    }
    unsafe {
        output.write(SIGroupedCandidateView {
            text: row.text.as_ptr(),
            text_bytes: row.text.len(),
            spelling: row.spelling.as_ptr(),
            spelling_bytes: row.spelling.len(),
            language: match row.language {
                CandidateLanguage::Chinese => 1,
                CandidateLanguage::English => 2,
                CandidateLanguage::Mixed => 3,
                CandidateLanguage::Literal => 0,
            },
            consumed_keys: row.consumed_keys,
            score_bits: row.score_bits,
            lexical_tokens: row.lexical_tokens,
        });
    }
    true
}

/// # Safety
/// Results must be null or uniquely owned, with no outstanding borrowed views.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_grouped_candidates_free(results: *mut SIGroupedCandidates) {
    if !results.is_null() {
        unsafe { drop(Box::from_raw(results)) };
    }
}
