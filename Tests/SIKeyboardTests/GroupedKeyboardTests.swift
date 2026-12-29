import Foundation
import Testing
import SICore
@testable import SIKeyboardModel

@MainActor
struct GroupedKeyboardTests {
    private func keyboard() async -> KeyboardSession {
        #expect(await CandidateEngine.prepareResources())
        let keyboard = KeyboardSession()
        var profile = keyboard.profile
        profile.keyboardLayout = .grouped
        keyboard.apply(profile)
        return keyboard
    }

    private func settle(_ keyboard: KeyboardSession) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while keyboard.awaitingCandidates && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!keyboard.awaitingCandidates)
    }

    @Test func layoutProfileDefaultsAndRoundTrips() throws {
        let decoder = JSONDecoder()
        var profile = KeyboardProfile()
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        #expect(json["keyboardLayoutID"] == nil)
        #expect(try decoder.decode(KeyboardProfile.self, from: JSONSerialization.data(withJSONObject: json)).keyboardLayout == .standard)
        json["keyboardLayoutID"] = "future-layout"
        #expect(try decoder.decode(KeyboardProfile.self, from: JSONSerialization.data(withJSONObject: json)).validated().keyboardLayout == .standard)
        profile.keyboardLayout = .grouped
        #expect(try decoder.decode(KeyboardProfile.self, from: JSONEncoder().encode(profile)).validated() == profile)
    }

    @Test func savedLayoutCanBeReadByAnIndependentKeyboardStore() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let app = KeyboardProfileStore(directory: directory)
        var profile = try await app.read(createIfMissing: true)
        profile.keyboardLayout = .grouped
        try await app.write(profile, revision: 2)
        try await app.write(KeyboardProfile(), revision: 1)
        let loaded = try await KeyboardProfileStore(directory: directory).read()
        #expect(loaded.keyboardLayout == .grouped)
    }

    @Test func literalAndGroupedOutputsDoNotTrainHypotheticalSpellings() async throws {
        let keyboard = await keyboard()
        var learned = 0
        var excluded = 0
        keyboard.didConfirm = { _ in learned += 1 }
        keyboard.excludeFromSentenceLearning = { excluded += 1 }
        for group in ["nm", "ui", "hj", "as", "op"] { keyboard.typeGroup(group) }
        keyboard.type(" ")
        try await settle(keyboard)
        #expect(learned == 0)
        keyboard.typeGroup("qw")
        keyboard.type("\n")
        #expect(learned == 0 && excluded == 1)
        keyboard.type("UnlistedIdentifier")
        keyboard.type("\n")
        #expect(excluded == 2)
    }

    @Test func groupedSpaceQueuesAndCommitsOnlyOnce() async throws {
        let keyboard = await keyboard()
        var output = ""
        var marked = ""
        var caret = 0
        keyboard.insert = { output += $0; marked = "" }
        keyboard.setMarkedText = { marked = $0; caret = $1.location }
        for group in ["nm", "ui", "hj", "as", "op"] { keyboard.typeGroup(group) }
        #expect(marked == "[nm][ui][hj][as][op]" && caret == marked.utf16.count)
        keyboard.type(" ")
        keyboard.typeGroup("nm")
        try await settle(keyboard)
        #expect(output == "你好")
        #expect(keyboard.buffer == "[nm]" && marked == "[nm]")
        #expect(keyboard.rows.last?.text == "[nm]" && keyboard.rows.last?.isLiteral == true)
        keyboard.type("\n")
        #expect(output == "你好[nm]" && keyboard.buffer.isEmpty)
    }

    @Test func groupedPrefixConsumesKeysAndKeepsTheRemainderMarked() async throws {
        let keyboard = await keyboard()
        var output = ""
        var marked = ""
        keyboard.insert = { output += $0; marked = "" }
        keyboard.setMarkedText = { text, _ in marked = text }
        for group in ["nm", "ui", "hj", "as", "op"] { keyboard.typeGroup(group) }
        try await settle(keyboard)
        let index = try #require(keyboard.rows.firstIndex { $0.text == "你" && $0.isPartial })
        keyboard.select(index, revision: keyboard.revision)
        try await settle(keyboard)
        #expect(output == "你")
        #expect(marked == "[hj][as][op]" && keyboard.buffer == marked)
        keyboard.move(by: -1)
        keyboard.backspace()
        #expect(keyboard.buffer == "[hj][op]")
        keyboard.cancelComposition()
        #expect(keyboard.buffer.isEmpty && marked.isEmpty && output == "你")
    }

    @Test func uppercaseInterpretationsAndExactLiteralAreRetained() async throws {
        let keyboard = await keyboard()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.typeGroup("HJ")
        keyboard.type("ello")
        try await settle(keyboard)
        #expect(keyboard.rows.contains { $0.text == "Hello" && $0.language == .english })
        #expect(keyboard.rows.last?.text == "[HJ]ello")
        keyboard.type("\n")
        #expect(output == "[HJ]ello")
        keyboard.type("SyntheticIdentifier42")
        try await settle(keyboard)
        #expect(keyboard.rows.last?.text == "SyntheticIdentifier42")
        keyboard.type("\n")
        #expect(output == "[HJ]elloSyntheticIdentifier42")
    }

    @Test func changingLayoutDefersUntilTheCurrentCompositionEnds() async throws {
        let keyboard = await keyboard()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.typeGroup("nm")
        var profile = keyboard.profile
        profile.keyboardLayout = .standard
        keyboard.apply(profile)
        #expect(keyboard.layout == .grouped && keyboard.buffer == "[nm]")
        keyboard.type("\n")
        #expect(output == "[nm]" && keyboard.layout == .standard)
        keyboard.type("ni")
        profile.keyboardLayout = .grouped
        keyboard.apply(profile)
        #expect(keyboard.layout == .standard && keyboard.input.buffer == "ni")
        keyboard.type(" ")
        try await settle(keyboard)
        #expect(output == "[nm]你" && keyboard.layout == .grouped)
        keyboard.typeGroup("nm")
        #expect(keyboard.buffer == "[nm]")
    }

    @Test func cancelledAndDetachedRequestsCannotCommitOrRestoreState() async throws {
        let keyboard = await keyboard()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.typeGroup("nm")
        try await settle(keyboard)
        let revision = keyboard.revision
        keyboard.typeGroup("ui")
        keyboard.select(0, revision: revision)
        #expect(output.isEmpty)
        keyboard.reset()
        try await Task.sleep(for: .milliseconds(30))
        #expect(keyboard.buffer.isEmpty && keyboard.rows.isEmpty)
        keyboard.typeGroup("nm")
        keyboard.validDocument = { false }
        try await settle(keyboard)
        #expect(keyboard.buffer.isEmpty && output.isEmpty)
    }

    @Test func groupedGraphemesDeleteAndMoveAtExactUTF16Boundaries() async {
        let keyboard = await keyboard()
        var marked = ""
        var caret = 0
        keyboard.setMarkedText = { marked = $0; caret = $1.location }
        keyboard.typeGroup("qw")
        keyboard.type("e")
        keyboard.type("\u{301}", isEmoji: true)
        #expect(marked == "[qw]e\u{301}" && caret == 6)
        keyboard.backspace()
        #expect(marked == "[qw]" && caret == 4)
        keyboard.type("👩‍💻", isEmoji: true)
        #expect(caret == marked.utf16.count)
        keyboard.move(by: -1)
        #expect(caret == 4)
        keyboard.backspace()
        #expect(marked == "👩‍💻" && caret == 0)
    }
}
