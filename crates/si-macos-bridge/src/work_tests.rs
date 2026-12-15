use super::*;

#[test]
fn work_owns_cache_after_the_client_handle_is_released() {
    let cache = si_conversion_cache_new();
    let work = unsafe { si_conversion_work_new(cache) };
    unsafe { si_conversion_cache_free(cache) };
    assert!(!unsafe { si_conversion_work_is_cancelled(work) });
    unsafe { si_conversion_work_cancel(work) };
    assert!(unsafe { si_conversion_work_is_cancelled(work) });
    unsafe { si_conversion_work_free(work) };
}

#[test]
fn cancelling_an_old_request_does_not_cancel_the_next_request() {
    let cache = si_conversion_cache_new();
    let old = unsafe { si_conversion_work_new(cache) };
    let next = unsafe { si_conversion_work_new(cache) };
    unsafe { si_conversion_work_cancel(old) };
    assert!(unsafe { si_conversion_work_is_cancelled(old) });
    assert!(!unsafe { si_conversion_work_is_cancelled(next) });
    unsafe {
        si_conversion_work_free(old);
        si_conversion_work_free(next);
        si_conversion_cache_free(cache);
    }
}
