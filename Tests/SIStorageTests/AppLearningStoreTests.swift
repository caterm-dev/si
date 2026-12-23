import Foundation
import Testing
import SIStorage
import SICore

struct AppLearningStoreTests {
    @Test func sharesOnePrivatePairWithIndependentSourceSnapshots() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-store-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let paragraph = "甲 乙"
        #expect(try await store.observe(bundle: "org.example.one", paragraphs: [paragraph]))
        #expect(try await !store.observe(bundle: "org.example.one", paragraphs: [paragraph]))
        #expect(try await !store.observe(bundle: "org.example.one", paragraphs: []))
        #expect(try await store.observe(bundle: "org.example.one", paragraphs: [paragraph]))
        #expect(try await store.observe(bundle: "org.example.two", paragraphs: [paragraph]))
        #expect(try await !store.observe(bundle: "org.example.one", paragraphs: [paragraph]))
        let profile = try #require(try await store.profile())
        #expect(profile.words == 2 && profile.grams == 1)
        let snapshot = try await store.openData()
        #expect(try await store.dataPage(snapshot, kind: .grams).entries.first?.count == 3)
        let directory = root.appending(path: "shared")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)) == ["app.silex", "app.sigram", "meta-v1.txt", "model.lock"])
        let permissions = try FileManager.default.attributesOfItem(atPath: directory.appending(path: "app.silex").path)
        #expect((permissions[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let metadata = try String(contentsOf: directory.appending(path: "meta-v1.txt"), encoding: .utf8)
        #expect(!metadata.contains(paragraph) && !metadata.contains("org.example"))
        try await store.clear()
        #expect(try await store.profile() == nil)
    }

    @Test func releasingDisabledAppSessionsKeepsModelsAndOtherAppSnapshotComparisons() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-release-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let paragraph = "你好 世界"
        _ = try await store.observe(bundle: "org.example.one", paragraphs: [paragraph])
        _ = try await store.observe(bundle: "org.example.two", paragraphs: [paragraph])
        let profiles = try await store.profile()
        let snapshot = try await store.openData()
        await store.resetSessions(in: ["org.example.one"])
        #expect(try await store.profile() == profiles)
        #expect(try await store.dataPage(snapshot, kind: .words).total > 0)
        #expect(try await !store.observe(bundle: "org.example.two", paragraphs: [paragraph]))
        #expect(try await store.observe(bundle: "org.example.one", paragraphs: [paragraph]))
    }

    @Test func discardsPerAppDirectoriesWithoutReadingThemAndPreservesSharedData() async throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appending(path: "si-app-discard-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        try files.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let old = root.appending(path: String(repeating: "a0", count: 32))
        let unrelated = root.appending(path: "other")
        try files.createDirectory(at: unrelated, withIntermediateDirectories: false)
        try files.createDirectory(at: old, withIntermediateDirectories: false)
        try Data("unreadable old model".utf8).write(to: old.appending(path: "app.silex"))
        let store = AppLearningStore(root: root)
        #expect(try await store.profile() == nil)
        #expect(!files.fileExists(atPath: old.path))
        #expect(files.fileExists(atPath: unrelated.path))
        #expect(try await store.observe(bundle: "org.example.one", paragraphs: ["甲 乙"]))
        try files.createDirectory(at: old, withIntermediateDirectories: false)
        let reopened = AppLearningStore(root: root)
        #expect(try await reopened.profile()?.words == 2)
        #expect(!files.fileExists(atPath: old.path))
        let id = try await reopened.openData()
        #expect(try await reopened.dataPage(id, kind: .grams).entries.first?.count == 1)
    }

    @Test func snapshotBytesAreTheOnlySnapshotQuotaAndOversizeIsSkipped() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-byte-cap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        #expect(RustAppLearning.maximumSnapshotBytes == 512 * 1_024)
        #expect(try await !store.observe(bundle: "org.example.oversize", paragraphs: [String(repeating: "x", count: 512 * 1_024 + 1)]))
        #expect(!FileManager.default.fileExists(atPath: root.path))
        let paragraphs = Array(repeating: "甲 乙", count: 300)
        #expect(try await store.observe(bundle: "org.example.manyparagraphs", paragraphs: paragraphs))
        #expect(try await !store.observe(bundle: "org.example.manyparagraphs", paragraphs: [String(repeating: "界", count: 512 * 1_024 / 3 + 1)]))
        #expect(try await !store.observe(bundle: "org.example.manyparagraphs", paragraphs: paragraphs))
    }

    @Test func appCountHasNoSeparateQuota() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-count-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        for index in 0..<17 {
            #expect(try await store.observe(bundle: "org.example.app\(index)", paragraphs: ["甲 乙"]))
        }
        #expect(try await store.profile()?.grams == 1)
    }
}
