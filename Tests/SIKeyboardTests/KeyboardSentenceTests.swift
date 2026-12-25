import Foundation
import Testing
import SICore
@testable import SIKeyboardModel

@MainActor
struct KeyboardSentenceTests {
    private func settle(_ keyboard: KeyboardSession) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while keyboard.input.pendingCandidateRequest != nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(keyboard.input.pendingCandidateRequest == nil)
    }

    @Test func onlyAnIdleReturnSamplesBeforeInsertion() async throws {
        let keyboard = KeyboardSession()
        var text = "你好"
        var samples: [String] = []
        keyboard.insert = { text += $0 }
        keyboard.willReturn = { samples.append(text) }
        keyboard.type("nihoa")
        keyboard.type("\n")
        #expect(samples.isEmpty)
        #expect(text == "你好nihoa")
        keyboard.type("\n")
        #expect(samples == ["你好nihoa"])
        #expect(text == "你好nihoa\n")

        keyboard.type("wo")
        keyboard.type(" ")
        keyboard.type("\n")
        try await settle(keyboard)
        #expect(samples.count == 2)
        #expect(samples.last?.hasSuffix("我") == true)
        #expect(text == samples.last.map { $0 + "\n" })

        keyboard.validDocument = { false }
        keyboard.type("\n")
        #expect(samples.count == 2)
        #expect(text == samples.last.map { $0 + "\n" })
    }

    @Test func currentLinePreservesUnicodeBoundaries() {
        #expect(KeyboardSentenceLearning.line(before: "earlier\r\n  今天一起吃饭  ") == "今天一起吃饭")
        #expect(KeyboardSentenceLearning.line(before: "earlier\n") == nil)
        #expect(KeyboardSentenceLearning.line(before: "\t  ") == nil)
        let tail = String(repeating: "好", count: 2_047)
        #expect(KeyboardSentenceLearning.line(before: "👩🏽‍💻" + tail) == tail)
        #expect(KeyboardSentenceLearning.line(before: "a\u{301}" + tail) == tail)
        #expect(KeyboardSentenceLearning.line(before: "😀" + tail.dropFirst()) == "😀" + tail.dropFirst())
    }

    @Test func rejectedOrChangedFieldsNeverReachTheModel() async {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let learning = KeyboardSentenceLearning(directory: directory)
        await learning.waitForPendingWork()
        #expect(learning.canRecord)
        #expect(learning.summary == SentenceLearningSummary())
        learning.recordReturn(eligible: { false }) {
            Issue.record("An ineligible field was read")
            return "Skipvax"
        }
        learning.recordReturn(eligible: { true }) { nil }
        var eligible = true
        learning.recordReturn(eligible: { eligible }) {
            eligible = false
            return "Skipvax"
        }
        await learning.waitForPendingWork()
        #expect(learning.error == nil && learning.model == nil)
    }

    @Test func protectsGeneratedValuesAndPinnedPhrasesBeforeInsertion() async throws {
        let keyboard = KeyboardSession()
        var excluded = false
        var protectedInsertions = 0
        keyboard.excludeFromSentenceLearning = { excluded = true }
        keyboard.insert = { _ in
            #expect(excluded)
            protectedInsertions += 1
        }
        keyboard.type("pwd")
        keyboard.runCommand(revision: keyboard.revision)
        #expect(protectedInsertions == 1)
        excluded = false
        var profile = KeyboardProfile()
        profile.phrases = [try UserPhrase(input: "zs", text: "测试用词", language: .simplifiedChinese, isPinned: true)]
        keyboard.apply(profile)
        keyboard.type("zs")
        try await settle(keyboard)
        keyboard.select(0, revision: keyboard.revision)
        #expect(protectedInsertions == 2)
    }

    @Test func learnsWithPersonalLearningOffAndPersistsIndependentOptOut() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let learning = KeyboardSentenceLearning(directory: directory)
        await learning.waitForPendingWork()
        try #require(learning.canRecord)
        let personal = KeyboardLearningStore(directory: directory)
        #expect(try await !personal.read().enabled)
        let store = SentenceLearningStore(profile: directory.appending(path: "SentenceLearning/model.si-user"))
        let keyboard = KeyboardSession()
        keyboard.sentenceModel = { learning.model }
        keyboard.willReturn = {
            learning.recordReturn(eligible: { true }) { "Skipvax\nSiGram quivora" }
        }
        keyboard.type("\n")
        keyboard.type("\n")
        keyboard.type("sigram")
        await learning.waitForPendingWork()
        try await settle(keyboard)
        #expect(!keyboard.rows.contains { $0.text == "SiGram" })
        let entries = try await store.load().entries
        #expect(entries.map(\.text).sorted() == ["SiGram", "quivora"])
        #expect(entries.allSatisfy { $0.count == 2 })
        #expect(learning.summary == SentenceLearningSummary(words: 2, sequences: 1))
        keyboard.reset()
        keyboard.type("sigram")
        try await settle(keyboard)
        #expect(keyboard.rows.contains { $0.text == "SiGram" && $0.language == .english })
        #expect(keyboard.rows.contains { $0.text == "sigram" && $0.isLiteral })
        keyboard.reset()
        learning.setEnabled(false)
        #expect(!learning.canRecord && learning.model == nil)
        await learning.waitForPendingWork()
        let reopened = KeyboardSentenceLearning(directory: directory)
        await reopened.waitForPendingWork()
        #expect(!reopened.canRecord && reopened.model == nil)
        #expect(reopened.summary == SentenceLearningSummary(words: 2, sequences: 1))
        reopened.recordReturn(eligible: { true }) {
            Issue.record("Read while disabled")
            return "Skipvax"
        }
        #expect(try await store.load().entries == entries)
        reopened.setEnabled(true)
        await reopened.waitForPendingWork()
        #expect(reopened.model != nil)
        #expect(try await !personal.read().enabled)
    }

    @Test func clearInvalidatesQueuedAndInFlightWrites() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let learning = KeyboardSentenceLearning(directory: directory)
        await learning.waitForPendingWork()
        learning.recordReturn(eligible: { true }, precedingText: { "SiGram quivora" })
        await learning.waitForPendingWork()
        try #require(learning.model != nil)
        for _ in 0..<SentenceLearningStore.maximumBatchSize {
            learning.recordReturn(eligible: { true }, precedingText: { String(repeating: "好", count: 2_048) })
        }
        #expect(!learning.canRecord)
        await Task.yield()
        learning.recordReturn(eligible: { true }, precedingText: { "Zornax" })
        learning.clear()
        #expect(learning.model == nil && !learning.canRecord)
        await learning.waitForPendingWork()
        #expect(learning.canRecord && learning.model == nil)
        #expect(learning.summary == SentenceLearningSummary())
        let reopened = KeyboardSentenceLearning(directory: directory)
        await reopened.waitForPendingWork()
        #expect(reopened.canRecord && reopened.model == nil)
        #expect(reopened.summary == SentenceLearningSummary())
    }

    @Test func corruptPreferencePausesUntilExplicitRecovery() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let folder = directory.appending(path: "SentenceLearning")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "enabled.json")
        try Data("invalid".utf8).write(to: file)
        let learning = KeyboardSentenceLearning(directory: directory)
        await learning.waitForPendingWork()
        #expect(!learning.canRecord && learning.error != nil)
        #expect(learning.summary == nil)
        #expect(try Data(contentsOf: file) == Data("invalid".utf8))
        learning.setEnabled(true)
        await learning.waitForPendingWork()
        #expect(learning.canRecord)
    }
}
