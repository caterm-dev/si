//! C ABI for the macOS Swift client. Engines are shared immutably during decoding.

mod app_data;
mod app_learning;
mod grouped;
mod models;
mod note_vault;
mod presentation;
#[cfg(test)]
mod work_tests;

use models::Models;
use std::ffi::{CStr, c_char};
use std::path::Path;
use std::ptr::{self, NonNull};
use std::sync::Arc;

use si_engine::resources::user::{UserLearningConfig, UserModelStore};
use si_engine::resources::{EngineConfig, EngineResources};
use si_engine::{
    Candidate, CandidateEngine, CandidateLanguage, ConversionBoundary, ConversionCache,
    ConversionOptions, ConversionPreferences, ConversionWork, CorrectionKind,
    CorrectionSensitivity, EnabledLanguages, PathPreference, PersonalPhrase, PrecedingTextCache,
    TokenPreference,
};

struct ResourceSet {
    base: Arc<EngineResources>,
    user: Option<Arc<EngineResources>>,
    app: Option<Arc<EngineResources>>,
}

struct OwnedResources(NonNull<ResourceSet>);

pub struct SIConversionCache(Arc<ConversionCache>);
pub struct SIConversionWork(ConversionWork);

#[repr(C)]
pub struct SIWordSuggestion {
    text: *const u8,
    bytes: usize,
}

/// # Safety
/// The engine must outlive all returned views. Text must be readable for len
/// bytes and output writable for capacity views, without overlapping text.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_next_words(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    output: *mut SIWordSuggestion,
    capacity: usize,
) -> usize {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return 0;
    };
    if text.is_null() || len == 0 || output.is_null() || capacity == 0 {
        return 0;
    }
    let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(text, len) }) else {
        return 0;
    };
    let words = engine.decoder.next_words(text);
    for (index, word) in words.iter().take(capacity).enumerate() {
        unsafe {
            output.add(index).write(SIWordSuggestion {
                text: word.as_ptr(),
                bytes: word.len(),
            });
        }
    }
    words.len().min(capacity)
}

/// # Safety
/// The engine must be null or live for the call. Queries may run concurrently.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_trim_caches(engine: *const SIEngine) {
    if let Some(engine) = unsafe { engine.as_ref() } {
        engine.decoder.trim_caches();
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn si_conversion_cache_new() -> *mut SIConversionCache {
    Box::into_raw(Box::new(SIConversionCache(Arc::default())))
}

/// # Safety
/// The cache must be null or uniquely owned. Work handles retain their own Arc.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_conversion_cache_free(cache: *mut SIConversionCache) {
    if !cache.is_null() {
        unsafe { drop(Box::from_raw(cache)) };
    }
}

/// # Safety
/// The optional cache must be live through this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_conversion_work_new(
    cache: *const SIConversionCache,
) -> *mut SIConversionWork {
    let cache = unsafe { cache.as_ref() }.map_or_else(Arc::default, |cache| Arc::clone(&cache.0));
    Box::into_raw(Box::new(SIConversionWork(ConversionWork::new(cache))))
}

/// # Safety
/// The handle must be live; cancellation may run concurrently with conversion.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_conversion_work_cancel(work: *const SIConversionWork) {
    if let Some(work) = unsafe { work.as_ref() } {
        work.0.cancel();
    }
}

/// # Safety
/// The handle must be live through this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_conversion_work_is_cancelled(work: *const SIConversionWork) -> bool {
    unsafe { work.as_ref() }.is_some_and(|work| work.0.is_cancelled())
}

/// # Safety
/// The handle must be null or uniquely owned, with no calls still using it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_conversion_work_free(work: *mut SIConversionWork) {
    if !work.is_null() {
        unsafe { drop(Box::from_raw(work)) };
    }
}

impl Drop for OwnedResources {
    fn drop(&mut self) {
        // SAFETY: this uniquely owns the stable allocation created by SIEngine::new.
        unsafe { drop(Box::from_raw(self.0.as_ptr())) };
    }
}

pub struct SIEngine {
    decoder: CandidateEngine<'static>,
    correction_sensitivity: Option<CorrectionSensitivity>,
    rerankers: Arc<Models>,
    // Field drop order keeps the resources alive until after the decoder drops.
    resources: OwnedResources,
}

impl SIEngine {
    fn new(
        base: Arc<EngineResources>,
        user: Option<EngineResources>,
        sensitivity: Option<CorrectionSensitivity>,
        rerankers: Arc<Models>,
    ) -> Self {
        Self::with_resources(base, user.map(Arc::new), None, sensitivity, rerankers)
    }

    fn with_resources(
        base: Arc<EngineResources>,
        user: Option<Arc<EngineResources>>,
        app: Option<Arc<EngineResources>>,
        sensitivity: Option<CorrectionSensitivity>,
        rerankers: Arc<Models>,
    ) -> Self {
        let resources = OwnedResources(NonNull::from(Box::leak(Box::new(ResourceSet {
            base,
            user,
            app,
        }))));
        // SAFETY: the allocation outlives the decoder and its data is immutable.
        let ResourceSet { base, user, app } = unsafe { resources.0.as_ref() };
        let decoder = CandidateEngine::with_app(base, user.as_deref(), app.as_deref())
            .with_correction_sensitivity(sensitivity);
        decoder.prepare_pinyin_correction();
        Self {
            decoder,
            correction_sensitivity: sensitivity,
            rerankers,
            resources,
        }
    }

    fn base(&self) -> &Arc<EngineResources> {
        // SAFETY: the resource allocation stays live for the engine's lifetime.
        &unsafe { self.resources.0.as_ref() }.base
    }

    fn user_snapshot(&self, user: EngineResources) -> Self {
        let resources = OwnedResources(NonNull::from(Box::leak(Box::new(ResourceSet {
            base: Arc::clone(self.base()),
            user: Some(Arc::new(user)),
            app: None,
        }))));
        // SAFETY: the new resource set retains the shared base allocations and
        // the new user data borrowed by the decoder, independently of the source.
        let user = unsafe { resources.0.as_ref() }
            .user
            .as_ref()
            .expect("owned user");
        let decoder = self.decoder.user_snapshot(user);
        decoder.prepare_pinyin_correction();
        Self {
            decoder,
            correction_sensitivity: self.correction_sensitivity,
            rerankers: Arc::clone(&self.rerankers),
            resources,
        }
    }

    fn app_snapshot(&self, app: EngineResources) -> Self {
        // SAFETY: resource Arcs retain the exact backing allocations borrowed by
        // the shared lookup and segmentation tables, even if this engine closes.
        let current = unsafe { self.resources.0.as_ref() };
        let resources = OwnedResources(NonNull::from(Box::leak(Box::new(ResourceSet {
            base: Arc::clone(&current.base),
            user: current.user.clone(),
            app: Some(Arc::new(app)),
        }))));
        // SAFETY: the stable allocation owns the app snapshot until after decoder drop.
        let app = unsafe { resources.0.as_ref() }
            .app
            .as_ref()
            .expect("owned app");
        let decoder = self.decoder.app_snapshot(app);
        decoder.prepare_pinyin_correction();
        Self {
            decoder,
            correction_sensitivity: self.correction_sensitivity,
            rerankers: Arc::clone(&self.rerankers),
            resources,
        }
    }
}

/// Compile-time host-read limit. Frontends cache this before reading client text.
#[unsafe(no_mangle)]
pub extern "C" fn si_preceding_text_utf16_limit() -> usize {
    EngineConfig::default().preceding_text_utf16_limit()
}

/// Allocate one transient, thread-safe cache for a client/session.
#[unsafe(no_mangle)]
pub extern "C" fn si_preceding_text_cache_new() -> *mut PrecedingTextCache {
    Box::into_raw(Box::default())
}

/// # Safety
/// The cache must be null or uniquely owned, with no queries still using it.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_preceding_text_cache_free(cache: *mut PrecedingTextCache) {
    if !cache.is_null() {
        unsafe {
            drop(Box::from_raw(cache));
        }
    }
}

/// # Safety
/// The engine must be live and exclusively accessible for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_set_correction(engine: *mut SIEngine, mode: u8) -> bool {
    let Some(engine) = (unsafe { engine.as_mut() }) else {
        return false;
    };
    let sensitivity = match mode {
        0 => None,
        1 => Some(CorrectionSensitivity::Conservative),
        2 => Some(CorrectionSensitivity::HigherRecall),
        _ => return false,
    };
    engine.decoder.set_correction_sensitivity(sensitivity);
    engine.correction_sensitivity = sensitivity;
    true
}

#[repr(C)]
pub struct SICorrectionView {
    kind: u8,
    word_start_bytes: usize,
    word_end_bytes: usize,
}

pub struct SICandidates(Vec<Candidate>);

#[repr(C)]
pub struct SIUserPhrase {
    spelling: *const u8,
    spelling_bytes: usize,
    text: *const u8,
    text_bytes: usize,
    language: u8,
    pinned: bool,
}

#[repr(C)]
pub struct SILearnedToken {
    spelling: *const u8,
    spelling_bytes: usize,
    text: *const u8,
    text_bytes: usize,
    language: u8,
    bonus: f64,
}

#[repr(C)]
pub struct SILearnedPath {
    consumed_bytes: usize,
    text: *const u8,
    text_bytes: usize,
    language: u8,
    frequency: f64,
    contextual: f64,
}

#[repr(C)]
pub struct SICandidateView {
    text: *const u8,
    text_bytes: usize,
    consumed_bytes: usize,
    lexical_tokens: usize,
    score_bits: f64,
    context_adjustment: f64,
    language: u8,
    completion: bool,
    word_ends: *const usize,
    word_end_count: usize,
    source_boundaries: *const usize,
    source_boundary_count: usize,
    confirmation_boundaries: *const ConversionBoundary,
    confirmation_boundary_count: usize,
    personal: bool,
    preferred: bool,
    verbatim: bool,
    token_bonus: f64,
    reranking_bonus: f64,
}

/// # Safety
/// The directory must be a NUL-terminated UTF-8 path to a fully validated
/// immutable app bundle. Its base.siindex
/// must remain immutable for the lifetime of this engine and all derivatives.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_open_indexed(directory: *const c_char) -> *mut SIEngine {
    if directory.is_null() {
        return ptr::null_mut();
    }
    let Ok(directory) = (unsafe { CStr::from_ptr(directory) }).to_str() else {
        return ptr::null_mut();
    };
    let directory = Path::new(directory);
    let Ok(resources) = (unsafe {
        EngineResources::open_bundled(
            &directory.join("main.silex"),
            &directory.join("words.sigram"),
            &directory.join("base.siindex"),
        )
    }) else {
        return ptr::null_mut();
    };
    Box::into_raw(Box::new(SIEngine::new(
        Arc::new(resources),
        None,
        None,
        Arc::default(),
    )))
}

/// # Safety
/// The lexicon path must be a valid NUL-terminated UTF-8 string. Grams may be null.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_open(
    lexicon: *const c_char,
    grams: *const c_char,
) -> *mut SIEngine {
    if lexicon.is_null() {
        return ptr::null_mut();
    }
    let Ok(lexicon) = (unsafe { CStr::from_ptr(lexicon) }).to_str() else {
        return ptr::null_mut();
    };
    let grams = if grams.is_null() {
        None
    } else {
        let Ok(grams) = (unsafe { CStr::from_ptr(grams) }).to_str() else {
            return ptr::null_mut();
        };
        Some(Path::new(grams))
    };
    let Ok(resources) = EngineResources::open(Path::new(lexicon), grams) else {
        return ptr::null_mut();
    };
    Box::into_raw(Box::new(SIEngine::new(
        Arc::new(resources),
        None,
        None,
        Arc::default(),
    )))
}

/// # Safety
/// The engine must be live and exclusively accessible. The directory must be a UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_load_reranker(
    engine: *mut SIEngine,
    directory: *const c_char,
) -> bool {
    unsafe { si_engine_load_model(engine, directory, 1) }
}

/// # Safety
/// Same exclusive engine access and string lifetime as si_engine_load_reranker.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_load_model(
    engine: *mut SIEngine,
    directory: *const c_char,
    model: u8,
) -> bool {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return false;
    };
    if directory.is_null() {
        return false;
    }
    let Ok(directory) = (unsafe { CStr::from_ptr(directory) }).to_str() else {
        return false;
    };
    engine.rerankers.load(Path::new(directory), model)
}

/// Select without I/O. Returns a nonzero revision for new background work, or zero if unchanged/invalid.
/// # Safety
/// The engine must remain live through the call. Concurrent const queries are allowed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_select_model(engine: *const SIEngine, model: u8) -> u64 {
    unsafe { engine.as_ref() }.map_or(0, |engine| engine.rerankers.select(model))
}

/// Load/release weights off the event thread, publishing only a still-current selection.
/// # Safety
/// The engine and optional UTF-8 C string must remain live through the call.
/// Serialize loading calls; const queries and selection changes may run concurrently.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_load_selected_model(
    engine: *const SIEngine,
    directory: *const c_char,
    model: u8,
    revision: u64,
) -> bool {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return false;
    };
    let directory = if directory.is_null() {
        None
    } else {
        let Ok(directory) = (unsafe { CStr::from_ptr(directory) }).to_str() else {
            return false;
        };
        Some(Path::new(directory))
    };
    engine.rerankers.load_selected(directory, model, revision)
}

unsafe fn user_store(profile: *const c_char) -> Option<UserModelStore> {
    if profile.is_null() {
        return None;
    }
    let path = unsafe { CStr::from_ptr(profile) }.to_str().ok()?;
    Some(UserModelStore::new(path))
}

#[repr(C)]
pub struct SIUserEntryView {
    text: *const u8,
    text_bytes: usize,
    reading: *const u8,
    reading_bytes: usize,
    index: u32,
    count: u64,
}

#[repr(C)]
#[derive(Default)]
pub struct SIUserSummary {
    words: usize,
    sequences: usize,
}

/// Distinct user vocabulary and two-to-five-word sequences, without enumeration or I/O.
/// # Safety
/// The engine must be null or live for the call. Concurrent queries are allowed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_user_summary(engine: *const SIEngine) -> SIUserSummary {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return SIUserSummary::default();
    };
    let resources = unsafe { engine.resources.0.as_ref() };
    let Some(user) = &resources.user else {
        return SIUserSummary::default();
    };
    SIUserSummary {
        words: user.lexicon().len(),
        sequences: user.grams().map_or(0, |grams| grams.sizes().iter().sum()),
    }
}

/// # Safety
/// Engine must be live and view writable. Returned byte slices borrow the engine.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_user_entry(
    engine: *const SIEngine,
    offset: usize,
    view: *mut SIUserEntryView,
) -> bool {
    let (Some(engine), Some(view)) = (unsafe { (engine.as_ref(), view.as_mut()) }) else {
        return false;
    };
    let resources = unsafe { engine.resources.0.as_ref() };
    let Some(word) = resources
        .user
        .as_ref()
        .and_then(|r| r.lexicon().words().nth(offset))
    else {
        return false;
    };
    *view = SIUserEntryView {
        text: word.text.as_ptr(),
        text_bytes: word.text.len(),
        reading: word.reading.map_or(ptr::null(), |r| r.key.as_ptr()),
        reading_bytes: word.reading.map_or(0, |r| r.key.len()),
        index: word.reading.map_or(u32::MAX, |r| r.index.0),
        count: word.count,
    };
    true
}

unsafe fn owned_entry(view: &SIUserEntryView) -> Option<si_engine::resources::user::UserEntry> {
    if view.text.is_null()
        || view.text_bytes == 0
        || view.text_bytes > 4096
        || view.reading_bytes > 256
    {
        return None;
    }
    let text =
        std::str::from_utf8(unsafe { std::slice::from_raw_parts(view.text, view.text_bytes) })
            .ok()?
            .to_owned();
    let reading = if view.index == u32::MAX {
        None
    } else {
        if view.reading.is_null() || view.reading_bytes == 0 {
            return None;
        }
        Some((
            view.index,
            unsafe { std::slice::from_raw_parts(view.reading, view.reading_bytes) }.to_vec(),
        ))
    };
    Some(si_engine::resources::user::UserEntry {
        text,
        reading,
        count: view.count,
    })
}

/// # Safety
/// Profile is a UTF-8 C string; optional entry pointers and their byte slices must be live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_edit_user_entry(
    profile: *const c_char,
    old: *const SIUserEntryView,
    new: *const SIUserEntryView,
) -> bool {
    unsafe { si_engine_edit_user_entry_with_base(ptr::null(), profile, old, new) }
}

/// # Safety
/// Same pointer contract as si_engine_edit_user_entry. A non-null engine must be live.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_edit_user_entry_with_base(
    engine: *const SIEngine,
    profile: *const c_char,
    old: *const SIUserEntryView,
    new: *const SIUserEntryView,
) -> bool {
    let Some(store) = (unsafe { user_store(profile) }) else {
        return false;
    };
    let old = match unsafe { old.as_ref() } {
        Some(v) => match unsafe { owned_entry(v) } {
            Some(v) => Some(v),
            None => return false,
        },
        None => None,
    };
    let new = match unsafe { new.as_ref() } {
        Some(v) => match unsafe { owned_entry(v) } {
            Some(v) => Some(v),
            None => return false,
        },
        None => None,
    };
    let store = match unsafe { engine.as_ref() } {
        Some(engine) => store.with_base(engine.base()),
        None => store,
    };
    store.edit_entry(old.as_ref(), new.as_ref()).is_ok()
}

/// # Safety
/// The engine must be live, profile must be a UTF-8 C string, and out must be writable.
/// On success, a non-null output is owned by the caller.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_load_user(
    engine: *const SIEngine,
    profile: *const c_char,
    out: *mut *mut SIEngine,
) -> bool {
    let (Some(engine), Some(store), Some(out)) =
        (unsafe { (engine.as_ref(), user_store(profile), out.as_mut()) })
    else {
        return false;
    };
    let Ok(user) = store.with_base(engine.base()).load() else {
        return false;
    };
    *out = user.map_or(ptr::null_mut(), |user| {
        Box::into_raw(Box::new(engine.user_snapshot(user)))
    });
    true
}

/// # Safety
/// The engine must be live. Profile and batch ID must be UTF-8 C strings.
/// Text must point to len initialized UTF-8 bytes and ends to count initialized byte offsets.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_ingest_user(
    engine: *const SIEngine,
    profile: *const c_char,
    batch_id: *const c_char,
    text: *const u8,
    len: usize,
    ends: *const usize,
    count: usize,
) -> bool {
    const MAX_BATCH_BYTES: usize = 128 * 1024;
    let (Some(engine), Some(store)) = (unsafe { (engine.as_ref(), user_store(profile)) }) else {
        return false;
    };
    if batch_id.is_null()
        || text.is_null()
        || len == 0
        || ends.is_null()
        || !(1..=32).contains(&count)
        || len > MAX_BATCH_BYTES
    {
        return false;
    }
    let Ok(batch_id) = (unsafe { CStr::from_ptr(batch_id) }).to_str() else {
        return false;
    };
    let Ok(text) = std::str::from_utf8(unsafe { std::slice::from_raw_parts(text, len) }) else {
        return false;
    };
    let ends = unsafe { std::slice::from_raw_parts(ends, count) };
    let mut start = 0;
    let mut submissions = Vec::with_capacity(count);
    for &end in ends {
        let Some(submission) = text.get(start..end).filter(|text| !text.is_empty()) else {
            return false;
        };
        submissions.push(submission);
        start = end;
    }
    if start != len {
        return false;
    }
    let lexicon = engine.base().lexicon();
    let store = store.with_base(engine.base());
    store
        .ingest_with_base_index(
            &engine.decoder.base_text_index(),
            batch_id,
            submissions.into_iter().flat_map(str::lines).map(Ok),
        )
        .is_ok()
        && store.learn(lexicon, &UserLearningConfig::default()).is_ok()
}

/// # Safety
/// Profile must be a valid UTF-8 C string.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_clear_user(profile: *const c_char) -> bool {
    unsafe { user_store(profile) }.is_some_and(|store| store.clear().is_ok())
}

/// # Safety
/// The handle must be null or returned by si_engine_open or si_engine_load_user, with no outstanding calls.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_close(engine: *mut SIEngine) {
    if !engine.is_null() {
        unsafe { drop(Box::from_raw(engine)) };
    }
}

/// # Safety
/// The handle must be live. Each nonempty byte slice and array must
/// point to initialized memory for the duration of the call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_candidates(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    preceding_text: *const u8,
    preceding_len: usize,
    languages: u8,
    preview: bool,
    phrases: *const SIUserPhrase,
    phrase_count: usize,
    tokens: *const SILearnedToken,
    token_count: usize,
    paths: *const SILearnedPath,
    path_count: usize,
) -> *mut SICandidates {
    // SAFETY: forward the same pointers and lengths under this function's contract.
    unsafe {
        si_engine_candidates_for_mode(
            engine,
            text,
            len,
            preceding_text,
            preceding_len,
            languages,
            preview,
            phrases,
            phrase_count,
            tokens,
            token_count,
            paths,
            path_count,
            u8::MAX,
            false,
        )
    }
}

/// # Safety
/// The engine must be live. Every nonempty pointer/length pair must point to initialized values.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_candidates_for_mode(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    preceding_text: *const u8,
    preceding_len: usize,
    languages: u8,
    preview: bool,
    phrases: *const SIUserPhrase,
    phrase_count: usize,
    tokens: *const SILearnedToken,
    token_count: usize,
    paths: *const SILearnedPath,
    path_count: usize,
    mode: u8,
    rerank: bool,
) -> *mut SICandidates {
    // SAFETY: forward the same borrowed buffers without a session cache.
    unsafe {
        si_engine_candidates_with_context_cache(
            engine,
            text,
            len,
            preceding_text,
            preceding_len,
            languages,
            preview,
            phrases,
            phrase_count,
            tokens,
            token_count,
            paths,
            path_count,
            mode,
            u8::from(rerank),
            ptr::null(),
        )
    }
}

/// # Safety
/// The engine, optional cache and all borrowed buffers must stay live through this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_candidates_with_context_cache(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    preceding_text: *const u8,
    preceding_len: usize,
    languages: u8,
    preview: bool,
    phrases: *const SIUserPhrase,
    phrase_count: usize,
    tokens: *const SILearnedToken,
    token_count: usize,
    paths: *const SILearnedPath,
    path_count: usize,
    mode: u8,
    model: u8,
    cache: *const PrecedingTextCache,
) -> *mut SICandidates {
    // SAFETY: all borrowed handles/buffers are forwarded unchanged.
    unsafe {
        si_engine_candidates_with_work(
            engine,
            text,
            len,
            preceding_text,
            preceding_len,
            languages,
            preview,
            phrases,
            phrase_count,
            tokens,
            token_count,
            paths,
            path_count,
            mode,
            model,
            cache,
            ptr::null(),
        )
    }
}

/// # Safety
/// All handles and buffers must stay live through the query. A work handle can
/// be cancelled concurrently and retains its client cache independently.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_candidates_with_work(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    preceding_text: *const u8,
    preceding_len: usize,
    languages: u8,
    preview: bool,
    phrases: *const SIUserPhrase,
    phrase_count: usize,
    tokens: *const SILearnedToken,
    token_count: usize,
    paths: *const SILearnedPath,
    path_count: usize,
    mode: u8,
    model: u8,
    cache: *const PrecedingTextCache,
    work: *const SIConversionWork,
) -> *mut SICandidates {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return ptr::null_mut();
    };
    let correction = match mode {
        0 => None,
        1 => Some(CorrectionSensitivity::Conservative),
        2 => Some(CorrectionSensitivity::HigherRecall),
        u8::MAX => engine.correction_sensitivity,
        _ => return ptr::null_mut(),
    };
    let bytes = if len == 0 {
        &[]
    } else if text.is_null() {
        return ptr::null_mut();
    } else {
        unsafe { std::slice::from_raw_parts(text, len) }
    };
    let Ok(text) = std::str::from_utf8(bytes) else {
        return ptr::null_mut();
    };
    // A null pointer means unavailable; a nonnull empty slice confirms field start.
    let preceding_text = if preceding_text.is_null() {
        None
    } else if preceding_len == 0 {
        Some("")
    } else {
        std::str::from_utf8(unsafe { std::slice::from_raw_parts(preceding_text, preceding_len) })
            .ok()
    };
    let languages = EnabledLanguages {
        chinese: languages & 1 != 0,
        english: languages & 2 != 0,
    };
    let phrases = if phrase_count == 0 {
        &[]
    } else if phrases.is_null() || phrase_count > 1_000 {
        return ptr::null_mut();
    } else {
        unsafe { std::slice::from_raw_parts(phrases, phrase_count) }
    };
    let phrases: Vec<_> = phrases
        .iter()
        .filter_map(|row| {
            if row.spelling.is_null()
                || row.text.is_null()
                || row.spelling_bytes > 64
                || row.text_bytes > 1_024
            {
                return None;
            }
            let spelling = std::str::from_utf8(unsafe {
                std::slice::from_raw_parts(row.spelling, row.spelling_bytes)
            })
            .ok()?;
            let text = std::str::from_utf8(unsafe {
                std::slice::from_raw_parts(row.text, row.text_bytes)
            })
            .ok()?;
            let language = match row.language {
                1 => CandidateLanguage::Chinese,
                2 => CandidateLanguage::English,
                _ => return None,
            };
            Some(PersonalPhrase {
                spelling,
                text,
                language,
                pinned: row.pinned,
            })
        })
        .collect();
    let tokens = if token_count == 0 {
        &[]
    } else if tokens.is_null() || token_count > 5_000 {
        return ptr::null_mut();
    } else {
        unsafe { std::slice::from_raw_parts(tokens, token_count) }
    };
    let tokens: Vec<_> = tokens
        .iter()
        .filter_map(|row| {
            if row.spelling.is_null()
                || row.text.is_null()
                || row.spelling_bytes > 128
                || row.text_bytes > 512
            {
                return None;
            }
            let spelling = std::str::from_utf8(unsafe {
                std::slice::from_raw_parts(row.spelling, row.spelling_bytes)
            })
            .ok()?;
            let text = std::str::from_utf8(unsafe {
                std::slice::from_raw_parts(row.text, row.text_bytes)
            })
            .ok()?;
            let language = match row.language {
                1 => CandidateLanguage::Chinese,
                2 => CandidateLanguage::English,
                _ => return None,
            };
            Some(TokenPreference {
                spelling,
                text,
                language,
                bonus: row.bonus,
            })
        })
        .collect();
    let paths = if path_count == 0 {
        &[]
    } else if paths.is_null() || path_count > 5_000 {
        return ptr::null_mut();
    } else {
        unsafe { std::slice::from_raw_parts(paths, path_count) }
    };
    let paths: Vec<_> = paths
        .iter()
        .filter_map(|row| {
            if row.text.is_null() || row.text_bytes > 512 {
                return None;
            }
            let text = std::str::from_utf8(unsafe {
                std::slice::from_raw_parts(row.text, row.text_bytes)
            })
            .ok()?;
            let language = match row.language {
                1 => CandidateLanguage::Chinese,
                2 => CandidateLanguage::English,
                3 => CandidateLanguage::Mixed,
                _ => return None,
            };
            Some(PathPreference {
                consumed_bytes: row.consumed_bytes,
                text,
                language,
                frequency: row.frequency,
                contextual: row.contextual,
            })
        })
        .collect();
    let preferences = ConversionPreferences {
        tokens: &tokens,
        paths: &paths,
    };
    let reranker = engine.rerankers.snapshot(model);
    let rows = engine.decoder.convert_with_work(
        text,
        languages,
        preview,
        &phrases,
        preferences,
        preceding_text,
        ConversionOptions {
            correction,
            reranker: reranker.as_deref(),
        },
        unsafe { cache.as_ref() },
        unsafe { work.as_ref() }.map(|work| &work.0),
    );
    Box::into_raw(Box::new(SICandidates(rows)))
}

/// # Safety
/// The handle must be live. For nonzero length, text must point to that many initialized bytes.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_engine_has_english_word_prefix(
    engine: *const SIEngine,
    text: *const u8,
    len: usize,
    minimum: usize,
) -> bool {
    let Some(engine) = (unsafe { engine.as_ref() }) else {
        return false;
    };
    if text.is_null() || len == 0 {
        return false;
    }
    let text = unsafe { std::slice::from_raw_parts(text, len) };
    std::str::from_utf8(text)
        .is_ok_and(|text| engine.decoder.has_english_word_prefix(text, minimum))
}

/// # Safety
/// A non-null handle must identify live results.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_candidates_count(results: *const SICandidates) -> usize {
    unsafe { results.as_ref() }.map_or(0, |results| results.0.len())
}

/// # Safety
/// A non-null handle must identify live results. View must be writable.
/// The text pointer in the view is borrowed until the results are freed.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_candidates_get(
    results: *const SICandidates,
    index: usize,
    view: *mut SICandidateView,
) -> bool {
    let Some(candidate) = unsafe { results.as_ref() }.and_then(|results| results.0.get(index))
    else {
        return false;
    };
    if view.is_null() {
        return false;
    }
    let language = match candidate.language {
        CandidateLanguage::Literal => 0,
        CandidateLanguage::Chinese => 1,
        CandidateLanguage::English => 2,
        CandidateLanguage::Mixed => 3,
    };
    unsafe {
        view.write(SICandidateView {
            text: candidate.text.as_ptr(),
            text_bytes: candidate.text.len(),
            consumed_bytes: candidate.consumed_bytes,
            lexical_tokens: candidate.lexical_tokens,
            score_bits: candidate.score_bits.unwrap_or(0.0),
            context_adjustment: candidate.context_adjustment,
            language,
            completion: candidate.completion,
            word_ends: candidate.word_ends.as_ptr(),
            word_end_count: candidate.word_ends.len(),
            source_boundaries: candidate.source_boundaries.as_ptr(),
            source_boundary_count: candidate.source_boundaries.len(),
            confirmation_boundaries: candidate.confirmation_boundaries.as_ptr(),
            confirmation_boundary_count: candidate.confirmation_boundaries.len(),
            personal: candidate.personal,
            preferred: candidate.preferred,
            verbatim: candidate.verbatim,
            token_bonus: candidate.token_bonus,
            reranking_bonus: candidate.reranking_bonus,
        });
    }
    true
}

/// # Safety
/// Results must be live and view must be writable when nonnull.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_candidates_get_correction(
    results: *const SICandidates,
    index: usize,
    view: *mut SICorrectionView,
) -> bool {
    let Some(correction) = (unsafe { results.as_ref() })
        .and_then(|rows| rows.0.get(index))
        .and_then(|candidate| candidate.correction)
    else {
        return false;
    };
    if view.is_null() {
        return false;
    }
    let kind = match correction.kind {
        CorrectionKind::MissingKey => 2,
        CorrectionKind::NeighborKey => 3,
        CorrectionKind::AdjacentSwap => 4,
    };
    unsafe {
        view.write(SICorrectionView {
            kind,
            word_start_bytes: correction.word_start_bytes,
            word_end_bytes: correction.word_end_bytes,
        });
    }
    true
}

/// # Safety
/// The handle must be null or returned by si_engine_candidates, with no outstanding borrows.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn si_candidates_free(results: *mut SICandidates) {
    if !results.is_null() {
        unsafe { drop(Box::from_raw(results)) };
    }
}

#[cfg(test)]
mod context_tests {
    use super::*;
    use si_engine::resources::{LexiconSource, build_lexicon, ingest_corpus};
    use std::io;
    use std::sync::atomic::{AtomicU64, Ordering};

    #[test]
    fn user_summary_counts_distinct_words_and_all_sequence_orders() -> io::Result<()> {
        let directory =
            std::env::temp_dir().join(format!("si-bridge-user-summary-{}", std::process::id()));
        std::fs::create_dir(&directory)?;
        let run = || -> io::Result<()> {
            let source = directory.join("base.csv");
            let lexicon = directory.join("base.silex");
            std::fs::write(
                &source,
                "text,reading,weight\nalpha,alpha,10\nbravo,bravo,10\ncharlie,charlie,10\ndelta,delta,10\necho,echo,10\n",
            )?;
            build_lexicon(
                &lexicon,
                &[LexiconSource {
                    index: si_engine::IndexId(1),
                    path: source,
                }],
            )?;
            let base = Arc::new(EngineResources::open(&lexicon, None)?);
            let empty = SIEngine::new(Arc::clone(&base), None, None, Arc::default());
            // SAFETY: empty remains live throughout these read-only calls; null is supported.
            unsafe {
                assert_eq!(si_engine_user_summary(&empty).words, 0);
                assert_eq!(si_engine_user_summary(&empty).sequences, 0);
                assert_eq!(si_engine_user_summary(ptr::null()).words, 0);
            }
            let store = UserModelStore::new(directory.join("model.si-user"));
            for batch in ["first", "repeat"] {
                store.ingest_with_order(
                    base.lexicon(),
                    batch,
                    [Ok("alpha bravo charlie delta echo")],
                    si_engine::resources::GramOrder::Fivegram,
                )?;
                let user = store.load()?.unwrap();
                let engine = SIEngine::new(Arc::clone(&base), Some(user), None, Arc::default());
                // SAFETY: engine owns the immutable user resources for the call.
                let summary = unsafe { si_engine_user_summary(&engine) };
                assert_eq!(summary.words, 5);
                // Four bigrams, three trigrams, two fourgrams and one fivegram.
                assert_eq!(summary.sequences, 10);
            }
            Ok(())
        };
        let result = run();
        std::fs::remove_dir_all(directory)?;
        result
    }

    #[test]
    fn user_handles_share_base_and_survive_source_release_without_old_user_data() -> io::Result<()>
    {
        let directory =
            std::env::temp_dir().join(format!("si-bridge-user-shared-{}", std::process::id()));
        std::fs::create_dir(&directory)?;
        let run = || -> io::Result<()> {
            let source = directory.join("base.csv");
            let lexicon = directory.join("base.silex");
            std::fs::write(&source, "text,reading,weight\nhello,hello,10\n")?;
            build_lexicon(
                &lexicon,
                &[LexiconSource {
                    index: si_engine::IndexId(1),
                    path: source,
                }],
            )?;
            let root = SIEngine::new(
                Arc::new(EngineResources::open(&lexicon, None)?),
                None,
                None,
                Arc::default(),
            );
            let mut handles: Vec<Box<SIEngine>> = Vec::new();
            for (name, text) in [("first", "FirstZxq"), ("second", "SecondZxq")] {
                let profile = directory.join(format!("{name}.si-user"));
                UserModelStore::new(&profile).ingest(root.base().lexicon(), name, [Ok(text)])?;
                let profile = std::ffi::CString::new(profile.to_str().unwrap()).unwrap();
                let mut handle = ptr::null_mut();
                let source = handles.last().map(Box::as_ref).unwrap_or(&root);
                // SAFETY: the source and C string remain live; output is writable.
                assert!(unsafe { si_engine_load_user(source, profile.as_ptr(), &mut handle) });
                assert!(!handle.is_null());
                // SAFETY: the successful loader returns a uniquely owned handle.
                handles.push(unsafe { Box::from_raw(handle) });
            }
            let second = handles.pop().unwrap();
            let first = handles.pop().unwrap();
            // SAFETY: these engines own their stable resource sets during the checks.
            let old_user =
                unsafe { Arc::downgrade(first.resources.0.as_ref().user.as_ref().unwrap()) };
            assert!(Arc::ptr_eq(root.base(), second.base()));
            drop(first);
            drop(root);
            assert!(old_user.upgrade().is_none());
            let rows = second.decoder.candidates(
                "hellosecondzxq",
                EnabledLanguages {
                    chinese: false,
                    english: true,
                },
            );
            assert!(rows.iter().any(|row| row.text == "hello SecondZxq"));
            assert!(
                !second
                    .decoder
                    .candidates("firstzxq", EnabledLanguages::default())
                    .iter()
                    .any(|row| row.text == "FirstZxq")
            );
            Ok(())
        };
        let result = run();
        std::fs::remove_dir_all(directory)?;
        result
    }

    #[test]
    fn bridge_distinguishes_unavailable_and_confirmed_empty_prefixes() -> io::Result<()> {
        static NEXT: AtomicU64 = AtomicU64::new(0);
        let directory = std::env::temp_dir().join(format!(
            "si-bridge-start-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::create_dir(&directory)?;
        let lexicon = directory.join("main.silex");
        let grams = directory.join("words.sigram");
        let seed = directory.join("seed.csv");
        std::fs::write(
            &seed,
            "text,reading,weight\n把,ba,100\n吧,ba,100\n我们,wo'men,100\n",
        )?;
        build_lexicon(
            &lexicon,
            &[LexiconSource {
                index: si_engine::IndexId(0),
                path: seed,
            }],
        )?;
        let corpus = directory.join("corpus.txt");
        std::fs::write(
            &corpus,
            ["把我们\n".repeat(96), "吧我们\n".repeat(4)].concat(),
        )?;
        ingest_corpus(&lexicon, &grams, &[corpus])?;
        let engine = SIEngine::new(
            Arc::new(EngineResources::open(&lexicon, Some(&grams))?),
            None,
            None,
            Arc::default(),
        );
        let candidates = |prefix: Option<&[u8]>| {
            let spelling = b"bawomen";
            // SAFETY: all borrowed buffers and the engine remain live for the complete call.
            let result = unsafe {
                si_engine_candidates(
                    &engine,
                    spelling.as_ptr(),
                    spelling.len(),
                    prefix.map_or(ptr::null(), |text| text.as_ptr()),
                    prefix.map_or(0, |text| text.len()),
                    1,
                    false,
                    ptr::null(),
                    0,
                    ptr::null(),
                    0,
                    ptr::null(),
                    0,
                )
            };
            assert!(!result.is_null());
            // SAFETY: the returned handle is uniquely owned; copy rows before freeing it.
            let rows = unsafe { (*result).0.clone() };
            unsafe { si_candidates_free(result) };
            rows
        };
        let unknown = candidates(None);
        assert!(unknown.iter().all(|row| row.context_adjustment == 0.0));
        assert_eq!(unknown, candidates(Some(&[0xff])));
        let start = candidates(Some(b""));
        assert_eq!(start[0].text, "把我们");
        assert!(start[0].context_adjustment > 0.0 && start[0].context_adjustment <= 2.5);
        let bad = start.iter().find(|row| row.text == "吧我们").unwrap();
        assert!(
            bad.context_adjustment > 0.0 && bad.context_adjustment < start[0].context_adjustment
        );
        assert_eq!(start, candidates(Some("我们? ".as_bytes())));
        assert_eq!(si_preceding_text_utf16_limit(), 96);
        drop(engine);
        std::fs::remove_dir_all(directory)?;
        Ok(())
    }
}
