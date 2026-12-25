import Foundation
import Testing
@testable import SIKeyboardModel

struct EmojiTests {
    private func catalog() throws -> EmojiCatalog {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../iOS/SIInput/Shared/Emoji.txt")
        return EmojiCatalog(source: try String(contentsOf: file, encoding: .utf8), supports: { _ in true })
    }

    @Test func completePalettePreservesSequencesAndGroupsTones() throws {
        let catalog = try catalog()
        #expect(catalog.sections.map(\.count) == [171, 388, 160, 131, 219, 85, 266, 224, 270])
        let families = catalog.sections.flatMap { $0 }
        let choices = families.flatMap(\.choices)
        #expect(choices.count == 3_944)
        #expect(Set(choices).count == choices.count)
        #expect(choices.allSatisfy { $0.count == 1 })
        #expect(catalog.frequent(EmojiUsage()).map(\.base) == EmojiCatalog.popular)
        let thumbs = try #require(families.first { $0.base == "👍" })
        #expect(thumbs.choices == ["👍", "👍🏻", "👍🏼", "👍🏽", "👍🏾", "👍🏿"])
        let pair = try #require(families.first { $0.base == "🤝" })
        #expect(pair.choices.count == 26)
        #expect(pair.choices.contains("🫱🏻‍🫲🏿"))
        #expect(families.first { $0.base == "👩‍💻" }?.choices.contains("👩🏽‍💻") == true)
        #expect(choices.contains("🇨🇳") && choices.contains("1️⃣") && choices.contains("🏳️‍🌈"))
    }

    @Test func filtersUnsupportedGlyphsWithoutSplittingSequences() {
        let catalog = EmojiCatalog(source: "👋 👋🏻 👋🏿\n🫠\n\n🇨🇳") { !["👋🏻", "🫠"].contains($0) }
        #expect(catalog.sections.first?.map(\.choices) == [["👋", "👋🏿"]])
        #expect(catalog.sections.last?.first?.base == "🇨🇳")
    }

    @MainActor @Test func panelTapsPreserveExactTextAndPendingSpelling() async throws {
        let keyboard = KeyboardSession()
        var output = ""
        keyboard.insert = { output += $0 }
        let choices = try catalog().sections.joined().flatMap(\.choices)
        for value in choices { keyboard.type(value, isEmoji: true) }
        #expect(output.utf8.elementsEqual(choices.joined().utf8))
        #expect(keyboard.input.buffer.isEmpty)
        output = ""
        keyboard.type("nihao")
        keyboard.type(" ")
        keyboard.type("ℹ️", isEmoji: true)
        for _ in 0..<500 where keyboard.input.pendingCandidateRequest != nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(output == "你好ℹ️")
        keyboard.type("he")
        keyboard.type("👩🏾‍💻", isEmoji: true)
        #expect(keyboard.input.buffer == "he👩🏾‍💻")
        keyboard.backspace()
        #expect(keyboard.input.buffer == "he")
        keyboard.cancelComposition()
    }

    @Test func frequentChoicesStayBoundedAndCanBeForgotten() throws {
        let catalog = try catalog()
        let thumbs = try #require(catalog.sections[1].first { $0.base == "👍" })
        let heart = EmojiFamily("❤️")
        var usage = EmojiUsage()
        usage.record("👍", in: thumbs)
        usage.record("👍🏾", in: thumbs)
        usage.record("❤️", in: heart)
        #expect(usage.ranked == ["👍", "❤️"])
        #expect(usage.preferred(thumbs) == "👍🏾")
        usage.record("❤️", in: heart)
        #expect(usage.ranked == ["❤️", "👍"])
        #expect(catalog.frequent(usage).count == 30)
        #expect(Set(catalog.frequent(usage).map(\.base)).count == 30)
        for item in catalog.sections[2].prefix(30) { usage.record(item.base, in: item) }
        #expect(usage.ranked.count == 30)
        #expect(usage.preferred(thumbs) == "👍")
        usage.clear()
        #expect(usage.ranked.isEmpty)
        usage.record("👍🏾", in: thumbs)
        usage.setEnabled(false)
        usage = try JSONDecoder().decode(EmojiUsage.self, from: JSONEncoder().encode(usage))
        usage.record("👍🏾", in: thumbs)
        #expect(usage.ranked.isEmpty && !usage.enabled)
        #expect(usage.preferred(thumbs) == "👍")
    }
}
