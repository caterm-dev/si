import Foundation
import Testing
import SICore
@testable import SIKeyboardModel

@MainActor
struct KeyboardTests {
    private func waitForSuggestions(_ keyboard: KeyboardSession) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while keyboard.suggestions.isEmpty && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(!keyboard.suggestions.isEmpty)
    }

    @Test func idleRepliesAndChainedPredictionsDoNotTrainOrConsumeSpace() async throws {
        let keyboard = KeyboardSession()
        var text = ""
        var confirms = 0
        keyboard.didConfirm = { _ in confirms += 1 }
        keyboard.insert = { text += $0 }
        keyboard.precedingText = { text }
        #expect(keyboard.rows.isEmpty)
        #expect(Array(keyboard.idleItems.prefix(6)) == ["好的", "收到", "谢谢", "没问题", "OK", "👍"])
        let initial = keyboard.revision
        keyboard.selectIdleItem(0, revision: initial)
        keyboard.selectIdleItem(1, revision: initial)
        #expect(text == "好的")
        #expect(confirms == 0)
        keyboard.type("\n")
        #expect(text == "好的\n")
        keyboard.type("wo")
        try await settle(keyboard)
        let me = try #require(keyboard.rows.firstIndex { $0.text == "我" && !$0.isPartial })
        keyboard.select(me, revision: keyboard.revision)
        for word in ["想", "去", "吃饭"] {
            try await waitForSuggestions(keyboard)
            let index = try #require(keyboard.suggestions.firstIndex(of: word))
            keyboard.selectIdleItem(index, revision: keyboard.revision)
        }
        #expect(text == "好的\n我想去吃饭")
        #expect(confirms == 1)
        try await waitForSuggestions(keyboard)
        keyboard.type(" ")
        #expect(text == "好的\n我想去吃饭 ")
        #expect(confirms == 1)
    }

    @Test func learningRefreshWaitsForDocumentAndDropsDetachedResults() async throws {
        let keyboard = KeyboardSession()
        var attached = false
        var reads = 0
        var output = ""
        keyboard.validDocument = { attached }
        keyboard.precedingText = { reads += 1; return "我" }
        keyboard.insert = { output += $0 }

        // The learning archive may finish loading before a text field is attached.
        keyboard.apply(KeyboardProfile(), memory: ApplicationMemorySnapshot())
        #expect(reads == 0)
        #expect(!keyboard.awaitingSuggestions)
        attached = true
        keyboard.refreshSuggestions()
        try await waitForSuggestions(keyboard)
        #expect(keyboard.suggestions.first == "想")
        let previousRevision = keyboard.revision
        attached = false
        keyboard.reset()
        attached = true
        keyboard.selectIdleItem(0, revision: previousRevision)
        #expect(output.isEmpty)
        keyboard.type("nihao")
        attached = false
        try await settle(keyboard)
        #expect(keyboard.input.buffer.isEmpty && keyboard.rows.isEmpty)
        #expect(output.isEmpty)
    }

    @Test func predictionsFollowCurrentFieldAndNeverReplaceComposition() async throws {
        let keyboard = KeyboardSession()
        var text = "Thank"
        keyboard.insert = { text += $0 }
        keyboard.precedingText = { text }
        keyboard.refreshSuggestions()
        try await waitForSuggestions(keyboard)
        #expect(keyboard.suggestions.first == "you")
        keyboard.selectIdleItem(0, revision: keyboard.revision)
        #expect(text == "Thank you")
        text = "我"
        keyboard.refreshSuggestions()
        try await waitForSuggestions(keyboard)
        let stale = keyboard.revision
        text = "你"
        keyboard.selectIdleItem(0, revision: stale)
        #expect(text == "你")
        try await waitForSuggestions(keyboard)
        #expect(keyboard.suggestions.first == "好")
        keyboard.allowsSuggestions = { false }
        keyboard.selectIdleItem(0, revision: keyboard.revision)
        #expect(text == "你")
        #expect(keyboard.idleItems == KeyboardSession.quickReplies)
        keyboard.allowsSuggestions = { true }
        keyboard.refreshSuggestions()
        keyboard.type("nihao")
        keyboard.selectIdleItem(0, revision: keyboard.revision)
        try await settle(keyboard)
        #expect(keyboard.input.buffer == "nihao")
        #expect(keyboard.suggestions.isEmpty)
        #expect(text == "你")
        keyboard.reset()
        keyboard.refreshSuggestions()
        keyboard.validDocument = { false }
        keyboard.selectIdleItem(0, revision: keyboard.revision)
        #expect(text == "你")
        #expect(keyboard.suggestions.isEmpty)
    }

    @Test func predictionsCanBeDisabledWithoutRemovingReplies() async throws {
        let keyboard = KeyboardSession()
        keyboard.precedingText = { "我" }
        var profile = try JSONDecoder().decode(KeyboardProfile.self, from: JSONEncoder().encode(KeyboardProfile()))
        #expect(profile.nextWordSuggestions)
        keyboard.refreshSuggestions()
        try await waitForSuggestions(keyboard)
        profile.nextWordSuggestions = false
        let saved = try JSONEncoder().encode(profile)
        keyboard.apply(try JSONDecoder().decode(KeyboardProfile.self, from: saved))
        #expect(!keyboard.profile.nextWordSuggestions)
        #expect(keyboard.idleItems == KeyboardSession.quickReplies)
        #expect(await CandidateEngine.nextWords(after: "我。").isEmpty)
        #expect(await CandidateEngine.nextWords(after: "我\n").isEmpty)
    }

    @Test func deletingAndMovingTheCaretInvalidatePendingSuggestions() async throws {
        let keyboard = KeyboardSession()
        var text = "我想"
        keyboard.precedingText = { text }
        keyboard.insert = { text += $0 }
        keyboard.erase = { _ = text.popLast() }
        keyboard.refreshSuggestions()
        try await waitForSuggestions(keyboard)
        let previous = keyboard.revision
        keyboard.backspace()
        #expect(keyboard.awaitingSuggestions)
        keyboard.selectIdleItem(0, revision: previous)
        keyboard.selectIdleItem(0, revision: keyboard.revision)
        #expect(text == "我")
        try await waitForSuggestions(keyboard)
        #expect(keyboard.suggestions.first == "想")
        text = "你"
        keyboard.refreshSuggestions()
        text = ""
        keyboard.refreshSuggestions()
        #expect(!keyboard.awaitingSuggestions)
        #expect(keyboard.idleItems == KeyboardSession.quickReplies)
        keyboard.selectIdleItem(1, revision: keyboard.revision)
        #expect(text == "收到")
        keyboard.reset()
        #expect(!keyboard.awaitingSuggestions)
    }

    private func settle(_ session: KeyboardSession) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while session.input.pendingCandidateRequest != nil && .now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(session.input.pendingCandidateRequest == nil)
    }

    @Test func inlineSpellingTracksEditsAndCommitsOnce() async throws {
        let keyboard = KeyboardSession()
        var marks: [String] = []
        var committed = ""
        var marked = ""
        keyboard.precedingText = { committed + marked }
        keyboard.setMarkedText = { text, selection in
            marks.append(text)
            marked = text
            #expect(selection == NSRange(location: text.utf16.count, length: 0))
        }
        keyboard.insert = { text in
            committed += text
            marked = ""
        }
        for letter in "nihao" { keyboard.type(String(letter)) }
        #expect(marks == ["n", "ni", "nih", "niha", "nihao"])
        #expect(committed.isEmpty)
        keyboard.type(" ")
        try await settle(keyboard)
        #expect(committed == "你好")
        #expect(marked.isEmpty && marks.count == 5)

        keyboard.type("biruzhege")
        try await settle(keyboard)
        let prefix = try #require(keyboard.rows.firstIndex { $0.text == "比如" && $0.isPartial })
        keyboard.select(prefix, revision: keyboard.revision)
        #expect(committed == "你好比如")
        #expect(marked == "zhege")
        keyboard.backspace()
        #expect(marked == "zheg")
        keyboard.type("\n")
        #expect(committed == "你好比如zheg")
        #expect(marked.isEmpty)
    }

    @Test func spaceDragAccumulatesMotionAndReverses() {
        var drag = SpaceDrag(start: CGPoint(x: 100, y: 200))
        #expect(drag.steps(to: CGPoint(x: 96, y: 200)).characters == 0)
        #expect(drag.steps(to: CGPoint(x: 91, y: 200)).characters == 0)
        #expect(drag.steps(to: CGPoint(x: 88, y: 200)).characters == -1)
        #expect(drag.steps(to: CGPoint(x: 60, y: 200)).characters == -3)
        #expect(drag.steps(to: CGPoint(x: 64, y: 200)).characters == 0)
        #expect(drag.steps(to: CGPoint(x: 81, y: 200)).characters == 2)
    }

    @Test func spaceDragContinuesAcrossBothAxesUntilRelease() {
        var drag = SpaceDrag(start: CGPoint(x: 100, y: 200))
        let first = drag.steps(to: CGPoint(x: 70, y: 170))
        #expect(first.characters == -3 && first.lines == -1)
        let second = drag.steps(to: CGPoint(x: 40, y: 140))
        #expect(second.characters == -3 && second.lines == -1)
        let reverse = drag.steps(to: CGPoint(x: 100, y: 200))
        #expect(reverse.characters == 6 && reverse.lines == 2)
    }

    @Test func verticalCaretMovesPreserveTextAndStayInCurrentDocument() {
        let keyboard = KeyboardSession()
        var before = "abcd\nx\n你好👍🏽end"
        var after = "!\nlast line"
        keyboard.precedingText = { before }
        keyboard.followingText = { after }
        keyboard.moveDocumentCaret = { offset in
            if offset < 0 {
                let moved = before.suffix(-offset)
                after = moved + after
                before.removeLast(moved.count)
            } else {
                let moved = after.prefix(offset)
                before += moved
                after.removeFirst(moved.count)
            }
        }
        let original = before + after
        keyboard.moveVertically(by: -1)
        #expect(before == "abcd\nx")
        keyboard.moveVertically(by: -1)
        #expect(before == "a")
        keyboard.moveVertically(by: 2)
        #expect(before == "abcd\nx\n你")
        #expect(before + after == original)
        keyboard.validDocument = { false }
        keyboard.moveVertically(by: 1)
        #expect(before == "abcd\nx\n你")
    }

    @Test func spaceDragStaysInsideSpellingAndRespectsQueuedConfirmation() async throws {
        let keyboard = KeyboardSession()
        var moves: [Int] = []
        var output = ""
        keyboard.moveDocumentCaret = { moves.append($0) }
        keyboard.insert = { output += $0 }
        keyboard.type("nihao")
        keyboard.move(by: -20)
        #expect(keyboard.input.cursor == 0)
        keyboard.move(by: 2)
        #expect(keyboard.input.cursor == 2)
        keyboard.move(by: 20)
        #expect(keyboard.input.cursor == 5)
        #expect(moves.isEmpty && output.isEmpty)
        keyboard.type(" ")
        keyboard.move(by: -1)
        #expect(keyboard.input.cursor == 5)
        try await settle(keyboard)
        #expect(output == "你好" && moves.isEmpty)
        keyboard.move(by: -2)
        keyboard.move(by: 1)
        keyboard.validDocument = { false }
        keyboard.move(by: 1)
        #expect(moves == [-2, 1])
        #expect(output == "你好")
    }

    @Test func inlineCaretCancellationAndDocumentChanges() {
        let keyboard = KeyboardSession()
        var marked = ""
        var caret = 0
        var writes = 0
        keyboard.setMarkedText = { text, selection in
            marked = text
            caret = selection.location
            writes += 1
        }
        keyboard.insert = { _ in Issue.record("Unexpected insertion") }
        keyboard.erase = { Issue.record("Unexpected deletion") }
        keyboard.type("a\u{301}b")
        #expect(caret == 3)
        keyboard.move(by: -1)
        #expect(caret == 2)
        keyboard.backspace()
        #expect(marked == "b" && caret == 0)
        keyboard.move(by: 1)
        keyboard.backspace()
        #expect(marked.isEmpty && caret == 0)

        keyboard.type("ni")
        keyboard.cancelComposition()
        #expect(marked.isEmpty && keyboard.input.buffer.isEmpty)
        keyboard.type("hao")
        let previous = writes
        keyboard.reset() // External selection change
        #expect(writes == previous)
        keyboard.type("shi")
        keyboard.validDocument = { false }
        keyboard.move(by: -1)
        keyboard.cancelComposition()
        #expect(writes == previous + 1)
        #expect(keyboard.input.buffer.isEmpty)
    }

    @Test func editsKeepCompletedRowsUntilConversionFinishes() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("n")
        #expect(keyboard.rows.isEmpty)
        keyboard.type("i")
        try await settle(keyboard)
        let original = keyboard.rows.map(\.id)
        #expect(keyboard.rows.contains { $0.language == .simplifiedChinese })
        let revision = keyboard.revision
        for letter in ["h", "a", "o"] {
            keyboard.type(letter)
            #expect(keyboard.rows.map(\.id) == original)
            #expect(keyboard.showingPreviousRows)
            #expect(keyboard.revision == revision)
        }
        keyboard.select(0, revision: keyboard.revision)
        #expect(output.isEmpty)
        #expect(keyboard.input.buffer == "nihao")
        try await settle(keyboard)
        #expect(!keyboard.showingPreviousRows)
        #expect(keyboard.rows.first?.text == "你好")
        #expect(keyboard.rows.contains { $0.isLiteral && $0.text == "nihao" })
        keyboard.select(0, revision: revision)
        #expect(output.isEmpty)
        keyboard.backspace()
        #expect(keyboard.rows.first?.text == "你好")
        keyboard.reset()
        #expect(keyboard.rows.isEmpty)
    }

    @Test func confirmationDuringEditUsesCurrentSpelling() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("ni")
        try await settle(keyboard)
        keyboard.type("hao")
        keyboard.type(" ")
        #expect(output.isEmpty)
        try await settle(keyboard)
        #expect(output == "你好")
        #expect(keyboard.rows.isEmpty)

        keyboard.type("ni")
        try await settle(keyboard)
        keyboard.type("hao")
        keyboard.type("\n")
        #expect(output == "你好nihao")
        #expect(keyboard.rows.isEmpty)
    }

    @Test func bilingualAndLiteral() async throws {
        let keyboard = KeyboardSession()
        var text = ""
        keyboard.insert = { text += $0 }
        keyboard.type("he")
        try await settle(keyboard)
        #expect(keyboard.rows.contains { $0.language == .english })
        #expect(keyboard.rows.contains { $0.language == .simplifiedChinese })
        #expect(keyboard.rows.contains { $0.isLiteral && $0.text == "he" })
        let revision = keyboard.revision
        keyboard.type("L")
        keyboard.select(0, revision: revision)
        keyboard.type("\n")
        #expect(text == "heL")
        keyboard.type("nihao")
        keyboard.type(" ")
        keyboard.type("X")
        keyboard.type("\n")
        try await settle(keyboard)
        #expect(text == "heL你好X")
    }

    @Test func displaySegmentationDoesNotChangeSpelling() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("nihao")
        try await settle(keyboard)
        keyboard.move(by: -3)
        let marked = keyboard.spelling
        #expect(marked.beforeCaret == "ni ")
        #expect(marked.afterCaret == "hao")
        keyboard.type("\n")
        #expect(output == "nihao")
        keyboard.type("ni'hao")
        try await settle(keyboard)
        #expect(keyboard.spelling.beforeCaret == "ni'hao")
    }

    @Test func correctionSegmentsTheTypedSpelling() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("nihoa")
        try await settle(keyboard)
        let first = try #require(keyboard.rows.first)
        #expect(first.isPinyinCorrection && first.text == "你好")
        #expect(keyboard.spelling.beforeCaret == "ni hoa")
        keyboard.move(by: -3)
        #expect(keyboard.spelling.beforeCaret == "ni ")
        #expect(keyboard.spelling.afterCaret == "hoa")
        keyboard.type("\n")
        #expect(output == "nihoa")

        keyboard.type("nihoa")
        try await settle(keyboard)
        keyboard.type("m")
        #expect(keyboard.spelling.beforeCaret == "ni hoam")
        keyboard.backspace()
        try await settle(keyboard)
        keyboard.select(0, revision: keyboard.revision)
        #expect(output == "nihoa你好")
    }

    @Test func pendingEditsKeepSpellingSpaces() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("nihao")
        try await settle(keyboard)
        #expect(keyboard.spelling.beforeCaret == "ni hao")
        keyboard.type("m")
        #expect(keyboard.spelling.beforeCaret == "ni haom")
        keyboard.type("a")
        #expect(keyboard.spelling.beforeCaret == "ni haoma")
        keyboard.backspace()
        #expect(keyboard.spelling.beforeCaret == "ni haom")
        keyboard.backspace()
        keyboard.move(by: -4)
        keyboard.type("x")
        #expect(keyboard.spelling.beforeCaret == "nx")
        #expect(keyboard.spelling.afterCaret == "i hao")
        keyboard.backspace()
        keyboard.move(by: 1)
        #expect(keyboard.spelling.beforeCaret == "ni ")
        #expect(keyboard.spelling.afterCaret == "hao")
        keyboard.type("'")
        #expect(keyboard.spelling.beforeCaret + keyboard.spelling.afterCaret == "ni'hao")
        keyboard.type("\n")
        #expect(output == "ni'hao")
        #expect(keyboard.spelling == KeyboardSpelling())
        keyboard.type("nihao")
        #expect(keyboard.spelling.beforeCaret == "nihao")
        try await settle(keyboard)
        keyboard.type("ma")
        try await settle(keyboard)
        #expect(keyboard.spelling.beforeCaret == "ni hao ma")
    }

    @Test func wholeCandidateHidesMatchingPrefix() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("ganjue")
        try await settle(keyboard)
        let matches = keyboard.rows.filter { $0.text == "感觉" }
        #expect(matches.count == 1)
        #expect(matches.first?.isPartial == false)
        #expect(keyboard.rows.contains { $0.text == "感" && $0.isPartial })
        #expect(keyboard.rows.contains { $0.text == "ganjue" && $0.isLiteral })
        keyboard.select(0, revision: keyboard.revision)
        #expect(output == "感觉")
        #expect(keyboard.input.buffer.isEmpty)
    }

    @Test func memoryPressureKeepsPendingAndSelectableCandidates() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("biruzhege")
        let pending = try #require(keyboard.input.pendingCandidateRequest)
        keyboard.trimCaches()
        #expect(keyboard.input.pendingCandidateRequest?.id == pending.id)
        #expect(!pending.isCancelled)
        try await settle(keyboard)
        let revision = keyboard.revision
        let rows = keyboard.rows
        let prefix = try #require(rows.firstIndex { $0.text == "比如" && $0.isPartial })
        keyboard.move(by: -1)
        let caret = keyboard.input.cursorUTF16Offset
        keyboard.trimCaches()
        #expect(keyboard.input.cursorUTF16Offset == caret)
        #expect(keyboard.rows == rows)
        keyboard.select(prefix, revision: revision)
        #expect(output == "比如")
        #expect(keyboard.input.buffer == "zhege")
        try await settle(keyboard)
        keyboard.select(prefix, revision: revision)
        #expect(output == "比如")
        #expect(keyboard.rows.contains { $0.isLiteral && $0.text == "zhege" })
    }

    @Test func prefixAndCaret() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("biruzhege")
        try await settle(keyboard)
        let index = try #require(keyboard.rows.firstIndex { $0.text == "比如" && $0.isPartial })
        keyboard.select(index, revision: keyboard.revision)
        #expect(output == "比如")
        #expect(keyboard.input.buffer == "zhege")
        #expect(keyboard.rows.isEmpty)
        keyboard.move(by: -2)
        keyboard.backspace()
        keyboard.type("E")
        keyboard.type("\n")
        #expect(output == "比如zhEge")
    }

    @Test func symbolsKeepTheirDisplayedBytes() {
        let keyboard = KeyboardSession()
        var text = ""
        keyboard.insert = { text += $0 }
        for key in ["，", "。", ",", ".", "!", "?", "/", "【", "】", "￥"] { keyboard.type(key) }
        #expect(text == "，。,.!?/【】￥")
    }

    @Test func numberPageThreePeriodsAreOneExactKey() {
        for symbols in KeyboardSymbols.allCases {
            let rows = symbols.numberRows
            #expect(rows.map(\.count) == [10, 10, 7])
            #expect(rows[1].last == "...")
            #expect(rows.flatMap { $0 }.filter { $0 == "..." }.count == 1)
            #expect(!symbols.symbolRows.flatMap { $0 }.contains("..."))
        }
        for layout in KeyboardLayout.allCases {
            let keyboard = KeyboardSession()
            var profile = keyboard.profile
            profile.keyboardLayout = layout
            keyboard.apply(profile)
            var output = ""
            keyboard.insert = { output += $0 }
            keyboard.type("...")
            #expect(output == "..." && Array(output.utf8) == [46, 46, 46])
        }
    }

    @Test func punctuationAndCancellation() async throws {
        let keyboard = KeyboardSession()
        var text = ""
        keyboard.insert = { text += $0 }
        keyboard.type("nihao")
        keyboard.type("，")
        try await settle(keyboard)
        #expect(text == "你好，")
        keyboard.type("nihao")
        keyboard.type(" ")
        keyboard.reset()
        keyboard.type("Host")
        keyboard.type(".")
        keyboard.type("test")
        keyboard.type("\n")
        #expect(text == "你好，Host.test")
        keyboard.type("shi")
        keyboard.validDocument = { false }
        keyboard.type(" ")
        #expect(keyboard.input.buffer.isEmpty)
        #expect(text == "你好，Host.test")
    }

    @Test func symbolChoiceSurvivesDeferredConfirmationWithoutLearning() async throws {
        for symbol in ["，", ",", "。", "！", "!", "【", "「"] {
            let keyboard = KeyboardSession()
            var text = ""
            keyboard.insert = { text += $0 }
            keyboard.didConfirm = { _ in Issue.record("Symbols must not train vocabulary") }
            keyboard.type("nihao")
            keyboard.type(symbol)
            try await settle(keyboard)
            #expect(text == "你好" + symbol)
            #expect(keyboard.input.buffer.isEmpty)
        }
    }

    @Test func retiredPunctuationSettingsAreIgnored() throws {
        var profile = KeyboardProfile()
        profile.theme = .dark
        profile.smartSpacing = false
        profile.displayLanguage = .english
        var legacy = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(profile)) as? [String: Any])
        legacy["punctuationBehavior"] = "retired-policy"
        legacy["punctuationCandidates"] = true
        legacy["punctuation"] = ["defaultStyle": "english", "overrides": [:]]
        let data = try JSONSerialization.data(withJSONObject: legacy)
        let restored = try JSONDecoder().decode(KeyboardProfile.self, from: data).validated()
        #expect(restored == profile)
        let saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(restored)) as? [String: Any])
        #expect(saved["punctuation"] == nil)
        #expect(saved["punctuationBehavior"] == nil)
        #expect(saved["punctuationCandidates"] == nil)
    }

    @Test func keyboardTranslationsMatch() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../iOS/SIInput/Shared")
        func strings(_ language: KeyboardLanguage) throws -> [String: String] {
            let file = root.appending(path: "\(language.identifier).lproj/Localizable.strings")
            let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
            return try #require(values as? [String: String])
        }
        let english = try strings(.english)
        let chinese = try strings(.simplifiedChinese)
        #expect(chinese["Display language"] == "显示语言")
        #expect(chinese["Follow System"] == "跟随系统")
        #expect(english.keys == chinese.keys)
        for (key, value) in english {
            let translation = try #require(chinese[key])
            #expect(value == key)
            #expect(!translation.isEmpty)
            let placeholders = /%(?:@|lld|ld)/
            #expect(value.matches(of: placeholders).map(\.output) == translation.matches(of: placeholders).map(\.output))
        }
    }

    @Test func keyHapticsCompatibility() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        var profile = KeyboardProfile()
        profile.theme = .dark
        var snapshot = try #require(JSONSerialization.jsonObject(with: encoder.encode(profile)) as? [String: Any])
        snapshot.removeValue(forKey: "keyHapticsID")
        let legacy = try JSONSerialization.data(withJSONObject: snapshot)
        #expect(try decoder.decode(KeyboardProfile.self, from: legacy).keyHaptics == .off)
        for strength in KeyboardProfile.KeyHaptics.allCases {
            profile.keyHaptics = strength
            #expect(try decoder.decode(KeyboardProfile.self, from: encoder.encode(profile)).validated() == profile)
        }
        snapshot["keyHapticsID"] = "unknown"
        let unknown = try JSONSerialization.data(withJSONObject: snapshot)
        let restored = try decoder.decode(KeyboardProfile.self, from: unknown).validated()
        #expect(restored.keyHaptics == .off)
        #expect(restored.theme == .dark)
        #expect(restored == (try decoder.decode(KeyboardProfile.self, from: legacy).validated()))
    }

    @Test func keyHapticsPreserveCompositionAndPendingResults() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("he")
        let pendingRevision = keyboard.revision
        var profile = keyboard.profile
        for strength in KeyboardProfile.KeyHaptics.allCases {
            profile.keyHaptics = strength
            keyboard.apply(profile)
            #expect(keyboard.profile.keyHaptics == strength)
            #expect(keyboard.revision == pendingRevision)
            #expect(keyboard.input.pendingCandidateRequest != nil)
            #expect(keyboard.input.buffer == "he")
        }
        try await settle(keyboard)
        keyboard.move(by: -1)
        let revision = keyboard.revision
        let candidates = keyboard.rows.map(\.id)
        for strength in KeyboardProfile.KeyHaptics.allCases {
            profile.keyHaptics = strength
            keyboard.apply(profile)
            #expect(keyboard.revision == revision)
            #expect(keyboard.input.cursor == 1)
            #expect(keyboard.rows.map(\.id) == candidates)
        }
        keyboard.type("\n")
        #expect(output == "he")
    }

    @Test func displayLanguageCompatibility() throws {
        var profile = KeyboardProfile()
        profile.theme = .dark
        let legacy = try JSONEncoder().encode(profile)
        let decoder = JSONDecoder()
        #expect(try decoder.decode(KeyboardProfile.self, from: legacy).displayLanguage == .system)
        profile.displayLanguage = .simplifiedChinese
        let data = try JSONEncoder().encode(profile)
        #expect(try decoder.decode(KeyboardProfile.self, from: data) == profile)
        let unknown = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "zh-Hans", with: "unknown")
        let restored = try decoder.decode(KeyboardProfile.self, from: Data(unknown.utf8)).validated()
        #expect(restored.displayLanguage == .system)
        #expect(restored.theme == .dark)
    }

    @Test func displayLanguagePreservesComposition() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        keyboard.type("he")
        try await settle(keyboard)
        keyboard.move(by: -1)
        let revision = keyboard.revision
        let candidates = keyboard.rows.map(\.id)
        var profile = keyboard.profile
        for language in [KeyboardLanguage.simplifiedChinese, .english, .system] {
            profile.displayLanguage = language
            keyboard.apply(profile)
            #expect(keyboard.profile.displayLanguage == language)
            #expect(keyboard.revision == revision)
            #expect(keyboard.input.cursor == 1)
            #expect(keyboard.rows.map(\.id) == candidates)
        }
        keyboard.type("\n")
        #expect(output == "he")
    }

    @Test func profileAndLearningRevisions() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = KeyboardProfileStore(directory: directory)
        var profile = try await store.read(createIfMissing: true)
        #expect(try await KeyboardProfileStore(directory: directory).read() == profile)
        profile.displayLanguage = .english
        profile.keyHaptics = .strong
        profile.ranking = false
        profile.phrases = [try UserPhrase(input: "zs", text: "测试用词", language: .simplifiedChinese, isPinned: true)]
        try await store.write(profile, revision: 2)
        try await store.write(KeyboardProfile(), revision: 1)
        #expect(try await store.read() == profile)
        let keyboard = KeyboardSession()
        keyboard.apply(profile)
        keyboard.type("zs")
        try await settle(keyboard)
        #expect(keyboard.rows.first?.text == "测试用词")
        let learning = KeyboardLearningStore(directory: directory)
        #expect(try await !learning.read().enabled)
        try await learning.save(ApplicationMemory(), enabled: false, revision: 2)
        try await learning.save(ApplicationMemory(), enabled: true, revision: 1)
        #expect(try await !learning.read().enabled)
    }

    @Test func settingsAndLearningBoundaries() async throws {
        let keyboard = KeyboardSession()
        var text = ""
        var memory = ApplicationMemory()
        keyboard.didConfirm = { memory.recordVocabulary($0) }
        keyboard.insert = { text += $0 }
        keyboard.precedingText = { text }
        let settings = KeyboardProfile()
        keyboard.apply(settings)
        keyboard.type("，")
        #expect(text == "，")
        #expect(keyboard.rows.isEmpty)
        #expect(memory.vocabulary.isEmpty)

        keyboard.type("shi")
        try await settle(keyboard)
        let alternative = try #require(keyboard.rows.indices.first { i in
            i > 0 && keyboard.rows[i].canLearn && !keyboard.rows[i].isPartial
        })
        let choice = keyboard.rows[alternative]
        keyboard.select(alternative, revision: keyboard.revision)
        keyboard.apply(settings, memory: memory.snapshot(vocabularyEnabled: true))
        keyboard.type("shi")
        try await settle(keyboard)
        #expect(keyboard.rows.first?.id == choice.id)
        keyboard.type(" ")
        #expect(memory.vocabulary.first?.correctionCount == 1)
        #expect(memory.vocabulary.first?.count == 2)
        keyboard.type("hello")
        try await settle(keyboard)
        let word = try #require(keyboard.rows.firstIndex { $0.language == .english && $0.text == "hello" })
        keyboard.select(word, revision: keyboard.revision)
        #expect(text.hasSuffix(" hello"))
    }

    @Test func literalCommandAndDisabledSettings() async throws {
        let keyboard = KeyboardSession()
        var text = ""
        keyboard.insert = { text += $0 }
        var settings = KeyboardProfile()
        settings.commands.enabled = false
        keyboard.apply(settings)
        keyboard.type("uuid")
        #expect(keyboard.command == nil)
        keyboard.type("\n")
        keyboard.type("host")
        keyboard.type(".")
        keyboard.type("test")
        try await settle(keyboard)
        #expect(keyboard.input.buffer == "host.test")
        keyboard.type("\n")
        #expect(text == "uuidhost.test")
        keyboard.apply(KeyboardProfile())
        keyboard.type("uuid")
        keyboard.runCommand(revision: keyboard.revision)
        #expect(UUID(uuidString: String(text.suffix(36))) != nil)
    }
}
