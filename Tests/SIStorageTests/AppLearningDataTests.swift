import Foundation
import Testing
import SICore
import SIStorage

struct AppLearningDataTests {
    @Test func browsingAndEntryDeletionUsePairedModelsAndPreserveUnchangedSampleComparison() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-data-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.browser"
        let paragraph = "hello world hello"
        _ = try await store.observe(bundle: bundle, paragraphs: [paragraph])
        _ = try await store.observe(bundle: "org.example.other", paragraphs: ["你好世界"])
        let profiles = try await store.profiles()
        let other = try #require(profiles.first { $0.bundle == "org.example.other" })
        let snapshot = try await store.openData(bundle: bundle)
        let words = try await store.dataPage(snapshot, kind: .words)
        let hello = try #require(words.entries.first { $0.text == "hello" })
        #expect(hello.count == 2)
        let grams = try await store.dataPage(snapshot, kind: .grams)
        let gram = try #require(grams.entries.first { $0.words.map(\.text) == ["hello", "world"] })
        try await store.deleteData(snapshot, kind: .grams, id: gram.id)
        let next = try await store.openData(bundle: bundle)
        let afterGram = try await store.dataPage(next, kind: .grams)
        #expect(afterGram.total == grams.total - 1)
        #expect(!afterGram.entries.contains { $0.words == gram.words })
        #expect(try await store.dataPage(next, kind: .words).entries == words.entries)
        let generation = await store.generation()
        let beforeWord = try await store.dataPage(next, kind: .words)
        let selected = try #require(beforeWord.entries.first { $0.text == "hello" })
        try await store.deleteData(next, kind: .words, id: selected.id)
        do {
            _ = try await store.observe(bundle: bundle, paragraphs: [paragraph], expectedGeneration: generation)
            Issue.record("A pre-deletion capture must not restore deleted entries")
        } catch {}
        #expect(try await !store.observe(bundle: bundle, paragraphs: [paragraph]))
        let final = try await store.openData(bundle: bundle)
        #expect(try await !store.dataPage(final, kind: .words).entries.contains { $0.text == "hello" })
        #expect(try await !store.dataPage(final, kind: .grams).entries.contains { $0.words.contains { $0.text == "hello" } })
        #expect(try await store.profiles().first { $0.bundle == other.bundle } == other)
        await store.closeData(final)
    }

    @Test func boundedPagesSearchAndOrderingStayOnOneSnapshotWhileLearningChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-data-pages-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.pages"
        let paragraphs = (0..<130).map { "https://fixture\($0).example" }
        _ = try await store.observe(bundle: bundle, paragraphs: paragraphs)
        let snapshot = try await store.openData(bundle: bundle)
        let first = try await store.dataPage(snapshot, kind: .words)
        let second = try await store.dataPage(snapshot, kind: .words, offset: 100)
        #expect(first.total == 130 && first.entries.count == 100 && second.entries.count == 30)
        #expect(Set(first.entries.map(\.id)).isDisjoint(with: second.entries.map(\.id)))
        let search = try await store.dataPage(snapshot, kind: .words, search: "FIXTURE12")
        #expect(search.total == 11)
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world"])
        #expect(try await store.dataPage(snapshot, kind: .words).entries == first.entries)
        do {
            try await store.deleteData(snapshot, kind: .words, id: first.entries[0].id)
            Issue.record("An older model revision must not delete a new row")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let latest = try await store.openData(bundle: bundle)
        #expect(try await store.dataPage(latest, kind: .words).total > first.total)
    }

    @Test func clearRecreateAndClosedSnapshotsCannotBeUsedForDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-data-clear-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.clear"
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world"])
        let old = try await store.openData(bundle: bundle)
        let id = try #require(try await store.dataPage(old, kind: .words).entries.first?.id)
        try await store.clear(bundle: bundle)
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world"])
        do {
            try await store.deleteData(old, kind: .words, id: id)
            Issue.record("Clear/recreate must invalidate old IDs even when the revision repeats")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let closed = try await store.openData(bundle: bundle)
        await store.closeData(closed)
        do {
            _ = try await store.dataPage(closed, kind: .words)
            Issue.record("Closed snapshots must release their reader")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let final = try await store.openData(bundle: bundle)
        #expect(try await store.dataPage(final, kind: .words).entries.contains { $0.text == "hello" })
    }
}
