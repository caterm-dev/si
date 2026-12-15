import Testing
import SICore

struct ChinesePunctuationTests {
    @Test func commonSymbolsProduceOneChineseMarkWithoutCandidateSelection() {
        var punctuation = ChinesePunctuation()
        let mappings = [",": "，", ".": "。", "/": "、", ";": "；", ":": "：", "!": "！", "?": "？",
                        "(": "（", ")": "）", "[": "【", "]": "】"]
        for (input, output) in mappings {
            #expect(punctuation.replacement(for: input) == output)
            #expect(punctuation.replacement(for: input) == output)
        }
        for input in ["", "a", "1", "\t", "\n", "@", "_", "=", "，", "。", "🙂", "..", "example.com"] {
            #expect(punctuation.replacement(for: input) == nil)
        }
    }

    @Test func quotesAlternateIndependentlyAndDoNotShareClientState() {
        var first = ChinesePunctuation()
        var second = ChinesePunctuation()
        #expect(first.replacement(for: "\"") == "“")
        #expect(first.replacement(for: "'") == "‘")
        #expect(first.replacement(for: ",") == "，")
        #expect(second.replacement(for: "\"") == "“")
        #expect(first.replacement(for: "\"") == "”")
        #expect(first.replacement(for: "'") == "’")
        #expect(first.replacement(for: "\"") == "“")
        first = ChinesePunctuation()
        #expect(first.replacement(for: "'") == "‘")
    }

    @Test func smartConfirmationSharesQuotesAndRetainsCompositionSafeguards() {
        var punctuation = ChinesePunctuation()
        let chinese = InputCandidate(text: "你好", language: .simplifiedChinese, score: 100)
        let mixed = InputCandidate(text: "hello中文", language: .simplifiedChinese, score: 100, isMixed: true)
        #expect(punctuation.replacement(for: "\"") == "“")
        let closing = CompositionBoundary.resolve(text: "\"", selected: mixed, explicitlySelected: false,
                                                  behavior: .smart, punctuation: &punctuation)
        #expect(closing.candidate == mixed && closing.replacement == "”")
        for symbol in [".", "/", "'", "@"] {
            let boundary = CompositionBoundary.resolve(text: symbol, selected: chinese, explicitlySelected: true,
                                                       behavior: .smart, punctuation: &punctuation)
            #expect(boundary.candidate == nil && boundary.replacement == nil && boundary.continuesComposition)
        }
        let english = InputCandidate(text: "hello", language: .english, score: 100)
        let protected = CompositionBoundary.resolve(text: "\"", selected: english, explicitlySelected: false,
                                                    behavior: .smart, punctuation: &punctuation)
        #expect(protected.candidate == nil && protected.replacement == nil)
        let unchanged = CompositionBoundary.resolve(text: "\"", selected: chinese, explicitlySelected: false,
                                                    behavior: .confirmCandidate, punctuation: &punctuation)
        #expect(unchanged.candidate == chinese && unchanged.replacement == nil)
        #expect(punctuation.replacement(for: "\"") == "“")
    }
}
