import CSIRust

/// Per-client transient search state. Rust owns all synchronization and checks
/// the complete input/model dependencies before reusing an ordinary frontier.
final class CandidateGenerationCache: @unchecked Sendable {
    let handle = si_conversion_cache_new()

    deinit { si_conversion_cache_free(handle) }
}

/// One immutable request owns this handle. Its only mutation is Rust's atomic
/// cancellation flag; cancellation never affects a newer request on the cache.
public final class CandidateWork: @unchecked Sendable {
    let handle: OpaquePointer?

    init(cache: CandidateGenerationCache) {
        handle = withExtendedLifetime(cache) { si_conversion_work_new(cache.handle) }
    }

    public var isCancelled: Bool { withExtendedLifetime(self) { si_conversion_work_is_cancelled(handle) } }

    public func cancel() { withExtendedLifetime(self) { si_conversion_work_cancel(handle) } }

    deinit { si_conversion_work_free(handle) }
}
