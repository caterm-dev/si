import Foundation
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct CandidateGenerationWorkerTests {
    private func request(_ text: String) throws -> CandidateRequest {
        var session = InputSession(engine: CandidateEngine(providers: []), candidateGeneration: .deferred)
        session.append(text)
        return try #require(session.pendingCandidateRequest)
    }

    @Test(.timeLimit(.minutes(1)))
    func replacesQueuedWorkAndNeverDeliversCancelledResults() async throws {
        let first = try request("first")
        let replaced = try request("replaced")
        let latest = try request("latest")
        let starts = AsyncStream<UUID>.makeStream()
        let deliveries = AsyncStream<CandidateResult>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let worker = CandidateGenerationWorker { request in
            starts.continuation.yield(request.id)
            if request.id == first.id { gate.wait() }
            return request.generate()
        }
        worker.submit(first) { deliveries.continuation.yield($0) }
        var started = starts.stream.makeAsyncIterator()
        #expect(await started.next() == first.id)
        worker.submit(replaced) { deliveries.continuation.yield($0) }
        worker.submit(latest) { deliveries.continuation.yield($0) }
        // Repainting the same revision must not cancel or duplicate it.
        worker.submit(latest) { deliveries.continuation.yield($0) }
        #expect(first.isCancelled && replaced.isCancelled && !latest.isCancelled)
        gate.signal()
        #expect(await started.next() == latest.id)
        var delivered = deliveries.stream.makeAsyncIterator()
        let result = try #require(await delivered.next())
        #expect(!result.isCancelled && result.candidates.map(\.text) == ["latest"])
        worker.cancel()
        starts.continuation.finish()
        deliveries.continuation.finish()
    }

    @Test(.timeLimit(.minutes(1)))
    func cancellationDropsPendingWorkAndNewSessionCanResume() async throws {
        let first = try request("old field")
        let pending = try request("pending")
        let resumed = try request("new field")
        let starts = AsyncStream<UUID>.makeStream()
        let deliveries = AsyncStream<CandidateResult>.makeStream()
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        let worker = CandidateGenerationWorker { request in
            starts.continuation.yield(request.id)
            if request.id == first.id { gate.wait() }
            return request.generate()
        }
        worker.submit(first) { deliveries.continuation.yield($0) }
        var started = starts.stream.makeAsyncIterator()
        #expect(await started.next() == first.id)
        worker.submit(pending) { deliveries.continuation.yield($0) }
        worker.cancel()
        worker.submit(resumed) { deliveries.continuation.yield($0) }
        #expect(first.isCancelled && pending.isCancelled)
        gate.signal()
        #expect(await started.next() == resumed.id)
        var delivered = deliveries.stream.makeAsyncIterator()
        #expect(await delivered.next()?.candidates.map(\.text) == ["new field"])
        worker.cancel()
        starts.continuation.finish()
        deliveries.continuation.finish()
    }
}
