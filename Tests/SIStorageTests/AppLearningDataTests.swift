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
        let paragraph = "甲 乙 甲"
        _ = try await store.observe(bundle: bundle, paragraphs: [paragraph])
        _ = try await store.observe(bundle: "org.example.other", paragraphs: ["你好世界"])
        let snapshot = try await store.openData()
        let words = try await store.dataPage(snapshot, kind: .words)
        let hello = try #require(words.entries.first { $0.text == "甲" })
        #expect(hello.count == 2)
        let grams = try await store.dataPage(snapshot, kind: .grams)
        let gram = try #require(grams.entries.first { $0.words.map(\.text) == ["甲", "乙"] })
        try await store.deleteData(snapshot, kind: .grams, id: gram.id)
        let next = try await store.openData()
        let afterGram = try await store.dataPage(next, kind: .grams)
        #expect(afterGram.total == grams.total - 1)
        #expect(!afterGram.entries.contains { $0.words == gram.words })
        #expect(try await store.dataPage(next, kind: .words).entries == words.entries)
        let generation = await store.generation()
        let beforeWord = try await store.dataPage(next, kind: .words)
        let selected = try #require(beforeWord.entries.first { $0.text == "甲" })
        try await store.deleteData(next, kind: .words, id: selected.id)
        do {
            _ = try await store.observe(bundle: bundle, paragraphs: [paragraph], expectedGeneration: generation)
            Issue.record("A pre-deletion capture must not restore deleted entries")
        } catch {}
        #expect(try await !store.observe(bundle: bundle, paragraphs: [paragraph]))
        let final = try await store.openData()
        #expect(try await !store.dataPage(final, kind: .words).entries.contains { $0.text == "甲" })
        #expect(try await !store.dataPage(final, kind: .grams).entries.contains { $0.words.contains { $0.text == "甲" } })
        #expect(try await store.dataPage(final, kind: .words).total == words.total - 1)
        await store.closeData(final)
    }

    @Test func boundedPagesSearchAndOrderingStayOnOneSnapshotWhileLearningChanges() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-data-pages-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.pages"
        let paragraphs = (0..<180).map { String(UnicodeScalar(0x4e00 + $0)!) }
        _ = try await store.observe(bundle: bundle, paragraphs: paragraphs)
        let snapshot = try await store.openData()
        let first = try await store.dataPage(snapshot, kind: .words)
        let second = try await store.dataPage(snapshot, kind: .words, offset: 100)
        // Only characters with usable Pinyin enter the Chinese model.
        #expect(first.total > 100 && first.entries.count == 100)
        #expect(second.entries.count == first.total - 100)
        #expect(Set(first.entries.map(\.id)).isDisjoint(with: second.entries.map(\.id)))
        let search = try await store.dataPage(snapshot, kind: .words, search: "一")
        #expect(search.total == 1)
        _ = try await store.observe(bundle: bundle, paragraphs: ["甲 乙"])
        #expect(try await store.dataPage(snapshot, kind: .words).entries == first.entries)
        do {
            try await store.deleteData(snapshot, kind: .words, id: try #require(first.entries.first).id)
            Issue.record("An older model revision must not delete a new row")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let latest = try await store.openData()
        #expect(try await store.dataPage(latest, kind: .words).total > first.total)
    }

    @Test func clearRecreateAndClosedSnapshotsCannotBeUsedForDeletion() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "si-app-data-clear-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.clear"
        _ = try await store.observe(bundle: bundle, paragraphs: ["甲 乙"])
        let old = try await store.openData()
        let id = try #require(try await store.dataPage(old, kind: .words).entries.first?.id)
        try await store.clear()
        _ = try await store.observe(bundle: bundle, paragraphs: ["甲 乙"])
        do {
            try await store.deleteData(old, kind: .words, id: id)
            Issue.record("Clear/recreate must invalidate old IDs even when the revision repeats")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let closed = try await store.openData()
        await store.closeData(closed)
        do {
            _ = try await store.dataPage(closed, kind: .words)
            Issue.record("Closed snapshots must release their reader")
        } catch AppLearningStore.Failure.staleSnapshot {}
        let final = try await store.openData()
        #expect(try await store.dataPage(final, kind: .words).entries.contains { $0.text == "甲" })
    }
}
