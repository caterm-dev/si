import Foundation
import Testing
@testable import SICore

@Suite(.serialized)
struct RankingModelLoadingTests {
    private func resources() throws -> URL {
        URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["SI_ENGINE_RESOURCE_DIRECTORY"]),
            isDirectory: true)
    }

    private func rows(_ engine: RustConversion, large: Bool = false) -> [InputCandidate] {
        engine.candidates(for: "zimu", languages: [.simplifiedChinese], precedingText: "看视频时请打开",
                          rerankingEnabled: true, useLargeModel: large)
    }

    @Test func openingResourcesAndDisablingRankingNeverLoadsWeights() async throws {
        let engine = try #require(RustConversion(lexicon: try resources().appending(path: "main.silex")))
        #expect(!rows(engine).isEmpty)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        #expect(rows(engine, large: true).allSatisfy { $0.rerankingBonus == 0 })
        let disabled = try #require(engine.prepareRankingModel(enabled: false, useLargeModel: true))
        #expect(await disabled.value)
        #expect(engine.prepareRankingModel(enabled: false, useLargeModel: false) == nil)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
    }

    @Test func selectedModelsAreSharedWithExistingUserSnapshotsAndReleasedOnSwitch() async throws {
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

        let small = try #require(engine.prepareRankingModel(enabled: true, useLargeModel: false))
        #expect(engine.prepareRankingModel(enabled: true, useLargeModel: false) == nil)
        #expect(await small.value)
        let smallRows = rows(engine)
        #expect(smallRows.contains { $0.rerankingBonus < 0 })
        #expect(rows(user) == smallRows)
        #expect(rows(engine, large: true).allSatisfy { $0.rerankingBonus == 0 })
        #expect(session.candidates == displayed)
        session.deleteBackward()
        session.append("u")
        #expect(session.candidates.contains { $0.rerankingBonus < 0 })

        let large = try #require(engine.prepareRankingModel(enabled: true, useLargeModel: true))
        // Selection takes effect before I/O completes: the old scorer is no longer usable.
        #expect(rows(user).allSatisfy { $0.rerankingBonus == 0 })
        #expect(await large.value)
        let largeRows = rows(engine, large: true)
        #expect(largeRows.contains { $0.rerankingBonus < 0 })
        #expect(rows(user, large: true) == largeRows)
        let smallBonuses = Dictionary(uniqueKeysWithValues: smallRows.map { ($0.id, $0.rerankingBonus) })
        #expect(largeRows.contains { smallBonuses[$0.id] != $0.rerankingBonus })

        let disabled = try #require(engine.prepareRankingModel(enabled: false, useLargeModel: true))
        #expect(rows(user, large: true).allSatisfy { $0.rerankingBonus == 0 })
        #expect(await disabled.value)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        #expect(rows(user, large: true).allSatisfy { $0.rerankingBonus == 0 })
    }

    @Test func missingUnselectedModelIsIgnoredAndRapidChangesCannotRestoreOldModels() async throws {
        let resources = try resources()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["main.silex", "RerankerSmall"] {
            try FileManager.default.createSymbolicLink(at: directory.appending(path: name),
                                                      withDestinationURL: resources.appending(path: name))
        }
        let engine = try #require(RustConversion(lexicon: directory.appending(path: "main.silex")))
        let small = try #require(engine.prepareRankingModel(enabled: true, useLargeModel: false))
        #expect(await small.value)
        #expect(rows(engine).contains { $0.rerankingBonus < 0 })
        let missing = try #require(engine.prepareRankingModel(enabled: true, useLargeModel: true))
        #expect(await missing.value == false)
        #expect(rows(engine, large: true).allSatisfy { $0.rerankingBonus == 0 })
        // A failed load is not retried by queries or repeated Settings assignments.
        #expect(engine.prepareRankingModel(enabled: true, useLargeModel: true) == nil)

        var jobs: [Task<Bool, Never>] = []
        for _ in 0..<4 {
            if let job = engine.prepareRankingModel(enabled: true, useLargeModel: false) { jobs.append(job) }
            if let job = engine.prepareRankingModel(enabled: true, useLargeModel: true) { jobs.append(job) }
        }
        let disabled = try #require(engine.prepareRankingModel(enabled: false, useLargeModel: false))
        for job in jobs { _ = await job.value }
        #expect(await disabled.value)
        #expect(rows(engine).allSatisfy { $0.rerankingBonus == 0 })
        #expect(rows(engine, large: true).allSatisfy { $0.rerankingBonus == 0 })
        let retry = try #require(engine.prepareRankingModel(enabled: true, useLargeModel: false))
        #expect(await retry.value)
        #expect(rows(engine).contains { $0.rerankingBonus < 0 })
    }
}
