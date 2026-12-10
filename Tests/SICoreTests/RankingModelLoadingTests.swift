import Foundation
import Testing
@testable import SICore

@Suite(.serialized)
struct RankingModelLoadingTests {
    private func resources() throws -> URL {
        URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SI_ENGINE_RESOURCE_DIRECTORY"]),
            isDirectory: true)
    }

    private func rows(_ engine: RustConversion) -> [InputCandidate] {
        engine.candidates(for: "zimu", languages: [.simplifiedChinese], precedingText: "看视频时请打开",
                          rerankingEnabled: true)
    }

    @Test func openingResourcesAndDisablingRankingNeverLoadsWeights() async throws {
        let engine = try #require(RustConversion(lexicon: try resources().appending(path: "main.silex")))
        #expect(!rows(engine).isEmpty)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        let disabled = try #require(engine.prepareRankingModel(enabled: false))
        #expect(await disabled.value)
        #expect(engine.prepareRankingModel(enabled: false) == nil)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
    }

    @Test func largeModelIsSharedWithExistingUserSnapshotsAndReleasedWhenDisabled() async throws {
        let resources = try resources()
        let engine = try #require(RustConversion(lexicon: resources.appending(path: "main.silex")))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = directory.appending(path: "model.si-user")
        try engine.ingestUserSentences(Array(repeating: "want books", count: 20), batchID: UUID(), at: profile)
        let user = try #require(try engine.loadUserModel(at: profile))
        #expect(rows(user).allSatisfy { $0.rerankingBonus == 0 })
        var session = InputSession(engine: CandidateEngine(usesCoverageAdjustedOrder: false))
        session.configure(languages: [.simplifiedChinese],
                          applicationMemory: ApplicationMemorySnapshot(sentenceModel: SentenceLearningModel(conversion: user)),
                          rerankingEnabled: true)
        session.setPrecedingText("看视频时请打开")
        session.append("zimu")
        let displayed = session.candidates

        let loading = try #require(engine.prepareRankingModel(enabled: true))
        #expect(engine.prepareRankingModel(enabled: true) == nil)
        #expect(await loading.value)
        let ranked = rows(engine)
        #expect(ranked.contains { $0.rerankingBonus < 0 })
        #expect(rows(user) == ranked)
        #expect(session.candidates == displayed)
        session.deleteBackward()
        session.append("u")
        #expect(session.candidates.contains { $0.rerankingBonus < 0 })

        let disabled = try #require(engine.prepareRankingModel(enabled: false))
        #expect(rows(user).allSatisfy { $0.rerankingBonus == 0 })
        #expect(await disabled.value)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        let reenabled = try #require(engine.prepareRankingModel(enabled: true))
        #expect(await reenabled.value)
        #expect(rows(user) == ranked)
    }

    @Test func missingLargeModelUsesStatisticsAndRetriesOnlyAfterToggle() async throws {
        let resources = try resources()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createSymbolicLink(at: directory.appending(path: "main.silex"),
                                                  withDestinationURL: resources.appending(path: "main.silex"))
        // Even a valid scorer under the retired name must not be loaded as a fallback.
        try FileManager.default.createSymbolicLink(at: directory.appending(path: "RerankerSmall"),
                                                  withDestinationURL: resources.appending(path: "RerankerLarge"))
        let engine = try #require(RustConversion(lexicon: directory.appending(path: "main.silex")))
        let missing = try #require(engine.prepareRankingModel(enabled: true))
        #expect(await missing.value == false)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        #expect(engine.prepareRankingModel(enabled: true) == nil)
        try FileManager.default.createSymbolicLink(at: directory.appending(path: "RerankerLarge"),
                                                  withDestinationURL: resources.appending(path: "RerankerLarge"))
        #expect(engine.prepareRankingModel(enabled: true) == nil)
        let disabled = try #require(engine.prepareRankingModel(enabled: false))
        #expect(await disabled.value)
        let retry = try #require(engine.prepareRankingModel(enabled: true))
        #expect(await retry.value)
        #expect(rows(engine).contains { $0.rerankingBonus < 0 })
    }

    @Test func rapidTogglesCannotRestoreDisabledRanking() async throws {
        let engine = try #require(RustConversion(lexicon: try resources().appending(path: "main.silex")))
        var jobs: [Task<Bool, Never>] = []
        for _ in 0..<4 {
            if let job = engine.prepareRankingModel(enabled: true) { jobs.append(job) }
            if let job = engine.prepareRankingModel(enabled: false) { jobs.append(job) }
        }
        // Explicitly finish disabled, whether the last release is already queued or complete.
        if let job = engine.prepareRankingModel(enabled: false) { jobs.append(job) }
        for job in jobs { _ = await job.value }
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        let retry = try #require(engine.prepareRankingModel(enabled: true))
        #expect(await retry.value)
        #expect(rows(engine).contains { $0.rerankingBonus < 0 })
    }
}
