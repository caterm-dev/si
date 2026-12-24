use std::ffi::{CStr, c_char};
use std::path::PathBuf;
use std::sync::Arc;

use crate::SIEngine;
use si_engine::resources::user::app::data::AppDataSnapshot;
use si_engine::resources::{AppLearningConfig, EngineResources, user::app::AppLearningSession};

#[unsafe(no_mangle)]
pub extern "C" fn si_app_learning_snapshot_byte_limit() -> usize {
    AppLearningConfig::default().max_snapshot_bytes()
}

pub struct SIAppLearning {
    // Drop the borrowed index before its backing resource owner.
    text_index: Arc<si_engine::segmentation::Segmenter<'static>>,
    _base: Arc<EngineResources>,
    pub(crate) session: AppLearningSession,
}

/// # Safety
/// The handle is exclusive and source is a live UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_learning_forget_source(
    handle: *mut SIAppLearning,
    source: *const c_char,
) {
    if source.is_null() {
        return;
    }
    if let (Some(handle), Ok(source)) = (
        unsafe { handle.as_mut() },
        unsafe { CStr::from_ptr(source) }.to_str(),
    ) {
        handle.session.forget_source(source);
    }
}

/// Load an existing app pair under its publication lock, sharing the base/user
/// snapshots and model slot. Call only on a background storage worker.
/// # Safety
/// Engine must be live, strings valid UTF-8 C strings and out writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_load_app(
    engine: *const SIEngine,
    directory: *const c_char,
    bundle: *const c_char,
    out: *mut *mut SIEngine,
) -> bool {
    let (Some(engine), Some(out)) = (unsafe { (engine.as_ref(), out.as_mut()) }) else {
        return false;
    };
    if directory.is_null() || bundle.is_null() {
        return false;
    }
    let (Ok(directory), Ok(bundle)) = (unsafe {
        (
            CStr::from_ptr(directory).to_str(),
            CStr::from_ptr(bundle).to_str(),
        )
    }) else {
        return false;
    };
    let Ok(snapshot) =
        AppDataSnapshot::open_with_base(PathBuf::from(directory), bundle.to_owned(), engine.base())
    else {
        return false;
    };
    let Ok(resources) = snapshot.into_resources() else {
        return false;
    };
    *out = Box::into_raw(Box::new(engine.app_snapshot(resources)));
    true
}

/// # Safety
/// Engine must be live; directory and bundle must be valid UTF-8 C strings.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_learning_open(
    engine: *const SIEngine,
    directory: *const c_char,
    bundle: *const c_char,
) -> *mut SIAppLearning {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return std::ptr::null_mut();
    };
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
    let Ok(session) = AppLearningSession::open_with_base(
        PathBuf::from(directory),
        bundle.to_owned(),
        engine.base(),
    ) else {
        return std::ptr::null_mut();
    };
    Box::into_raw(Box::new(SIAppLearning {
        text_index: engine.decoder.base_text_index(),
        _base: engine.base().clone(),
        session,
    }))
}

/// # Safety
/// Handle must be live and serialized with observation and close.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_learning_last_matched_words(handle: *const SIAppLearning) -> usize {
    unsafe { handle.as_ref() }.map_or(0, |h| h.session.last_matched_words())
}

/// # Safety
/// Handle must be null or uniquely owned with no outstanding calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_learning_close(handle: *mut SIAppLearning) {
    if !handle.is_null() {
        drop(unsafe { Box::from_raw(handle) });
    }
}

/// # Safety
/// Handle must be exclusive. Source is a live UTF-8 C string. Text/ends are readable buffers, or null for an empty snapshot.
/// Offsets are UTF-8 bytes. Returns -1 on error, 0 when unchanged, 1 when published.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_app_learning_observe(
    handle: *mut SIAppLearning,
    source: *const c_char,
    text: *const u8,
    len: usize,
    ends: *const usize,
    count: usize,
) -> i32 {
    let Some(handle) = (unsafe { handle.as_mut() }) else {
        return -1;
    };
    if source.is_null() {
        return -1;
    }
    let Ok(source) = (unsafe { CStr::from_ptr(source) }).to_str() else {
        return -1;
    };
    if source.is_empty() {
        return -1;
    }
    if len > handle.session.max_snapshot_bytes() {
        return 0;
    }
    if count == 0 {
        return if len == 0 {
            handle
                .session
                .observe_source(source, &handle.text_index, &[])
                .map(i32::from)
                .unwrap_or(-1)
        } else {
            -1
        };
    }
    // Every nonempty paragraph consumes at least one byte; this is buffer validation, not a count quota.
    if text.is_null() || ends.is_null() || count > len {
        return -1;
    }
    let Ok(text) = (unsafe { std::str::from_utf8(std::slice::from_raw_parts(text, len)) }) else {
        return -1;
    };
    let mut start = 0;
    let mut paragraphs = Vec::with_capacity(count);
    for &end in unsafe { std::slice::from_raw_parts(ends, count) } {
        let Some(paragraph) = text.get(start..end).filter(|s| !s.is_empty()) else {
            return -1;
        };
        paragraphs.push(paragraph);
        start = end;
    }
    if start != len {
        return -1;
    }
    match handle
        .session
        .observe_source(source, &handle.text_index, &paragraphs)
    {
        Ok(changed) => i32::from(changed),
        Err(_) => -1,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use si_engine::resources::{LexiconSource, build_lexicon};
    use std::ffi::CString;
    use std::sync::atomic::{AtomicUsize, Ordering};

    #[test]
    fn app_decoder_owns_shared_indexes_after_source_engine_closes() -> std::io::Result<()> {
        static NEXT: AtomicUsize = AtomicUsize::new(0);
        let root = std::env::temp_dir().join(format!(
            "si-bridge-app-shared-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&root)?;
        let run = || -> std::io::Result<()> {
            let prepare = |name: &str, csv: &str| -> std::io::Result<EngineResources> {
                let source = root.join(format!("{name}.csv"));
                let lexicon = root.join(format!("{name}.silex"));
                std::fs::write(&source, csv)?;
                build_lexicon(
                    &lexicon,
                    &[LexiconSource {
                        index: si_engine::IndexId(1),
                        path: source,
                    }],
                )?;
                EngineResources::open(&lexicon, None)
            };
            let engine = Box::new(SIEngine::new(
                Arc::new(prepare("base", "text,reading,weight\nhello,hello,10\n")?),
                Some(prepare(
                    "user",
                    "text,reading,weight\nGlobalZxq,globalzxq,10\n",
                )?),
                None,
                Arc::default(),
            ));
            let app = root.join("app");
            let bundle = "org.example.synthetic";
            AppLearningSession::open(app.clone(), bundle.into())?
                .observe(engine.base().lexicon(), &["甲 ZyqApp"])?;
            let app = CString::new(app.to_str().unwrap()).unwrap();
            let bundle = CString::new(bundle).unwrap();
            let mut combined = std::ptr::null_mut();
            // SAFETY: all input handles, strings and output storage remain live during the call.
            assert!(unsafe {
                si_engine_load_app(
                    engine.as_ref(),
                    app.as_ptr(),
                    bundle.as_ptr(),
                    &mut combined,
                )
            });
            assert!(!combined.is_null());
            // SAFETY: the source and both C strings remain live while opening.
            let learning =
                unsafe { si_app_learning_open(engine.as_ref(), app.as_ptr(), bundle.as_ptr()) };
            assert!(!learning.is_null());
            // SAFETY: the returned learning handle is live and owns its index.
            assert!(unsafe {
                Arc::ptr_eq(&(*learning).text_index, &engine.decoder.base_text_index())
            });
            drop(engine);
            // SAFETY: successful load returns a uniquely owned engine, independently retained.
            let combined = unsafe { Box::from_raw(combined) };
            let rows = combined.decoder.candidates(
                "helloglobalzxqjia",
                si_engine::EnabledLanguages {
                    chinese: true,
                    english: true,
                },
            );
            assert!(rows.iter().any(|row| row.text == "hello GlobalZxq 甲"));
            let text = "乙 AnotherZxq".as_bytes();
            let end = text.len();
            // SAFETY: the learning handle retains its base owner after the source
            // engine closes; all supplied buffers remain live through observation.
            assert_eq!(
                unsafe {
                    si_app_learning_observe(
                        learning,
                        c"fixture".as_ptr(),
                        text.as_ptr(),
                        text.len(),
                        &end,
                        1,
                    )
                },
                1
            );
            unsafe { si_app_learning_close(learning) };
            Ok(())
        };
        let result = run();
        std::fs::remove_dir_all(root)?;
        result
    }
}
