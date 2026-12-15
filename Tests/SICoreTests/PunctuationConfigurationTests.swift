import Testing
import SICore

struct PunctuationConfigurationTests {
    @Test func defaultsConvertOnlyCommaAndPeriod() {
        var punctuation = ChinesePunctuation()
        let configuration = PunctuationConfiguration()
        for symbol in PunctuationSymbol.allCases {
            let expected = symbol == .comma || symbol == .period ? symbol.chinese : nil
            #expect(punctuation.replacement(for: symbol.rawValue, configuration: configuration) == expected)
        }
        for text in ["", "@", "_", "🙂", "..", "，", "。", "example.com"] {
            #expect(punctuation.replacement(for: text, configuration: configuration) == nil)
        }
    }

    @Test func individualOverridesWinAndRemovingThemFollowsGlobalStyle() {
        var punctuation = ChinesePunctuation()
        var configuration = PunctuationConfiguration(defaultStyle: .english, overrides: [.slash: .chinese])
        #expect(punctuation.replacement(for: "/", configuration: configuration) == "、")
        #expect(punctuation.replacement(for: ",", configuration: configuration) == nil)
        configuration.defaultStyle = .chinese
        configuration.overrides[.comma] = .english
        #expect(punctuation.replacement(for: ",", configuration: configuration) == nil)
        #expect(punctuation.replacement(for: ";", configuration: configuration) == "；")
        configuration.overrides[.comma] = nil
        #expect(punctuation.replacement(for: ",", configuration: configuration) == "，")
        #expect(punctuation.replacement(for: "@", configuration: configuration) == nil)
    }

    @Test func englishQuotesDoNotAdvanceClientLocalChineseQuoteState() {
        var punctuation = ChinesePunctuation()
        let english = PunctuationConfiguration(defaultStyle: .english, overrides: [:])
        #expect(punctuation.replacement(for: "\"", configuration: english) == nil)
        #expect(punctuation.replacement(for: "\"") == "“")
        #expect(punctuation.replacement(for: "'", configuration: english) == nil)
        #expect(punctuation.replacement(for: "'") == "‘")
        #expect(punctuation.replacement(for: "\"") == "”")
        #expect(punctuation.replacement(for: "'") == "’")
    }

    @Test func smartConfirmationUsesPreferencesWithoutChangingConfirmationSafeguards() {
        var punctuation = ChinesePunctuation()
        let chinese = InputCandidate(text: "你好", language: .simplifiedChinese, score: 100)
        let configuration = PunctuationConfiguration()
        for symbol in [",", ";", ":", "!", "?", "(", ")", "[", "]", "\""] {
            let boundary = CompositionBoundary.resolve(text: symbol, selected: chinese, explicitlySelected: false,
                behavior: .smart, punctuation: &punctuation, configuration: configuration)
            #expect(boundary.candidate == chinese)
            // A nil replacement lets the original English key reach the host exactly once.
            #expect(boundary.replacement == (symbol == "," ? "，" : nil))
        }
        let englishStyle = PunctuationConfiguration(defaultStyle: .english, overrides: [:])
        #expect(CompositionBoundary.resolve(text: ",", selected: chinese, explicitlySelected: false,
            behavior: .smart, punctuation: &punctuation, configuration: englishStyle).replacement == nil)
        for symbol in [".", "/", "'", "@"] {
            let boundary = CompositionBoundary.resolve(text: symbol, selected: chinese, explicitlySelected: true,
                behavior: .smart, punctuation: &punctuation, configuration: .allChinese)
            #expect(boundary.candidate == nil && boundary.replacement == nil && boundary.continuesComposition)
        }
        for behavior in [PunctuationBehavior.asTyped, .confirmCandidate] {
            let boundary = CompositionBoundary.resolve(text: ",", selected: chinese, explicitlySelected: false,
                behavior: behavior, punctuation: &punctuation, configuration: configuration)
            #expect(boundary.replacement == nil)
            #expect((boundary.candidate != nil) == (behavior == .confirmCandidate))
        }
        let english = InputCandidate(text: "hello", language: .english, score: 100)
        let boundary = CompositionBoundary.resolve(text: ",", selected: english, explicitlySelected: false,
            behavior: .smart, punctuation: &punctuation, configuration: .allChinese)
        #expect(boundary.candidate == nil && boundary.replacement == nil)
    }
}
