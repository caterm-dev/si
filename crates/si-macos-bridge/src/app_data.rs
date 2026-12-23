//! Owned inspection snapshots and bounded pages. All calls run on the Swift storage actor.
use std::ffi::{CStr, c_char};
use std::path::PathBuf;

use si_engine::resources::user::app::data::{AppDataSnapshot, DataKind, DataPage};

use crate::{SIUserEntryView, app_learning::SIAppLearning};

pub struct SIAppData(AppDataSnapshot);
pub struct SIAppDataPage(DataPage);

#[repr(C)]
pub struct SIAppDataSummary {
    revision: u64,
    updated: u64,
    words: usize,
    grams: usize,
}

#[repr(C)]
pub struct SIAppDataEntryView {
    id: usize,
    count: u64,
    word_count: usize,
}

fn kind(value: u8) -> Option<DataKind> {
    match value {
        0 => Some(DataKind::Words),
        1 => Some(DataKind::Grams),
        _ => None,
    }
}

/// # Safety
/// Both arguments must be valid UTF-8 C strings. NULL reports failure without exposing source data.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_open(
    directory: *const c_char,
    bundle: *const c_char,
) -> *mut SIAppData {
    unsafe { si_app_data_open_with_base(std::ptr::null(), directory, bundle) }
}

/// # Safety
/// Pass a live engine for linked profiles. Both strings must be valid UTF-8.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_open_with_base(
    engine: *const crate::SIEngine,
    directory: *const c_char,
    bundle: *const c_char,
) -> *mut SIAppData {
    if directory.is_null() || bundle.is_null() {
        return std::ptr::null_mut();
    }
    let (Ok(directory), Ok(bundle)) = (unsafe {
        (
            CStr::from_ptr(directory).to_str(),
            CStr::from_ptr(bundle).to_str(),
        )
    }) else {
        return std::ptr::null_mut();
    };
    match unsafe { engine.as_ref() } {
        Some(engine) => AppDataSnapshot::open_with_base(
            PathBuf::from(directory),
            bundle.to_owned(),
            engine.base(),
        ),
        None => AppDataSnapshot::open(PathBuf::from(directory), bundle.to_owned()),
    }
    .map_or(std::ptr::null_mut(), |data| {
        Box::into_raw(Box::new(SIAppData(data)))
    })
}

/// # Safety
/// Handle must be NULL or uniquely owned, without outstanding calls or borrowed views.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_close(handle: *mut SIAppData) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// # Safety
/// Handle must be live and summary must be writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_summary(
    handle: *const SIAppData,
    summary: *mut SIAppDataSummary,
) -> bool {
    let (Some(handle), Some(summary)) = (unsafe { (handle.as_ref(), summary.as_mut()) }) else {
        return false;
    };
    *summary = SIAppDataSummary {
        revision: handle.0.revision,
        updated: handle.0.updated,
        words: handle.0.words(),
        grams: handle.0.grams(),
    };
    true
}

/// # Safety
/// Handle must be exclusive. Search is a UTF-8 buffer (NULL is allowed only for zero bytes).
/// kind: 0 words, 1 grams. limit must be 1..100. Returned pages are independently owned.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_page(
    handle: *mut SIAppData,
    data_kind: u8,
    search: *const u8,
    search_bytes: usize,
    ascending: bool,
    offset: usize,
    limit: usize,
) -> *mut SIAppDataPage {
    let (Some(handle), Some(kind)) = (unsafe { handle.as_mut() }, kind(data_kind)) else {
        return std::ptr::null_mut();
    };
    if search.is_null() && search_bytes != 0 {
        return std::ptr::null_mut();
    }
    let bytes = if search_bytes == 0 {
        &[]
    } else {
        unsafe { std::slice::from_raw_parts(search, search_bytes) }
    };
    let Ok(search) = std::str::from_utf8(bytes) else {
        return std::ptr::null_mut();
    };
    handle
        .0
        .page(kind, search, ascending, offset, limit)
        .map_or(std::ptr::null_mut(), |page| {
            Box::into_raw(Box::new(SIAppDataPage(page)))
        })
}

/// # Safety
/// Page must be NULL or uniquely owned, without outstanding calls or borrowed views.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_page_free(page: *mut SIAppDataPage) {
    if !page.is_null() {
        drop(unsafe { Box::from_raw(page) });
    }
}

/// # Safety
/// Page must be live. Returns the filtered total, independent of page length.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_page_total(page: *const SIAppDataPage) -> usize {
    unsafe { page.as_ref() }.map_or(0, |page| page.0.total)
}

/// # Safety
/// Page must be live and view writable. False means index is out of range.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_page_entry(
    page: *const SIAppDataPage,
    index: usize,
    view: *mut SIAppDataEntryView,
) -> bool {
    let (Some(page), Some(view)) = (unsafe { (page.as_ref(), view.as_mut()) }) else {
        return false;
    };
    let Some(entry) = page.0.entries.get(index) else {
        return false;
    };
    *view = SIAppDataEntryView {
        id: entry.id,
        count: entry.count,
        word_count: entry.words.len(),
    };
    true
}

/// # Safety
/// Page must be live and view writable. Returned UTF-8 slices borrow the page until page_free.
/// index == UINT32_MAX means no primary reading. Exact text/reading bytes are preserved.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_page_word(
    page: *const SIAppDataPage,
    index: usize,
    token: usize,
    view: *mut SIUserEntryView,
) -> bool {
    let (Some(page), Some(view)) = (unsafe { (page.as_ref(), view.as_mut()) }) else {
        return false;
    };
    let Some(word) = page
        .0
        .entries
        .get(index)
        .and_then(|entry| entry.words.get(token))
    else {
        return false;
    };
    *view = SIUserEntryView {
        text: word.text.as_ptr(),
        text_bytes: word.text.len(),
        reading: word.reading.as_ptr(),
        reading_bytes: word.reading.len(),
        index: word.index,
        count: word.count,
    };
    true
}

/// # Safety
/// Data must be live; session is NULL or exclusive and must refer to this same app directory.
/// Returns 1 success, 0 stale snapshot, -1 storage/argument failure. Always refresh after success.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_data_delete(
    data: *const SIAppData,
    session: *mut SIAppLearning,
    data_kind: u8,
    id: usize,
) -> i32 {
    let (Some(data), Some(kind)) = (unsafe { data.as_ref() }, kind(data_kind)) else {
        return -1;
    };
    let session = unsafe { session.as_mut() }.map(|session| &mut session.session);
    match data.0.delete(kind, id, session) {
        Ok(()) => 1,
        Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => 0,
        Err(_) => -1,
    }
}
