import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

/// One active conversion and one replaceable pending request per client.
/// Immutable requests cross to the worker; host/UI objects stay on MainActor.
@MainActor
final class CandidateGenerationWorker {
    private struct Job: Sendable {
        let request: CandidateRequest
        let deliver: @MainActor @Sendable (CandidateResult) -> Void
    }

    private let generate: @Sendable (CandidateRequest) -> CandidateResult
    private var active: Job?
    private var pending: Job?
    private var task: Task<Void, Never>?

    init(generate: @escaping @Sendable (CandidateRequest) -> CandidateResult = { $0.generate() }) {
        self.generate = generate
    }

    func submit(_ request: CandidateRequest, deliver: @escaping @MainActor @Sendable (CandidateResult) -> Void) {
        guard !request.isCancelled, request.id != active?.request.id, request.id != pending?.request.id else { return }
        active?.request.cancel()
        pending?.request.cancel()
        pending = Job(request: request, deliver: deliver)
        startNext()
    }

    func cancel() {
        active?.request.cancel()
        pending?.request.cancel()
        pending = nil
        task?.cancel()
    }

    private func startNext() {
        guard task == nil, let job = pending else { return }
        pending = nil
        active = job
        let generate = generate
        task = Task.detached(priority: .userInitiated) { [weak self] in
            let result = generate(job.request)
            await self?.finished(job, result: result)
        }
    }

    private func finished(_ job: Job, result: CandidateResult) {
        guard active?.request.id == job.request.id else { return }
        active = nil
        task = nil
        if pending == nil, !job.request.isCancelled, !result.isCancelled { job.deliver(result) }
        startNext()
    }

    deinit {
        active?.request.cancel()
        pending?.request.cancel()
        task?.cancel()
    }
}
