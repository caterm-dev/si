import Testing
import SICore

struct PunctuationConfigurationTests {
    @Test func smartDefaultsUseOnlyTheAdjacentCharacter() {
        let configuration = PunctuationConfiguration()
        #expect(configuration.defaultStyle == .smart && configuration.overrides.isEmpty)
        for symbol in PunctuationSymbol.allCases {
            for before in ["汉", "漢", "〇", "神", "𠀀", "𠀀\u{E0100}", "a中", "％", "，", "。", "！", "、", "”", "）", "》", "…", "—"] {
                var punctuation = ChinesePunctuation()
                let output = punctuation.replacement(for: symbol.rawValue, configuration: configuration, before: before)
                #expect(output == String(symbol.chinese.prefix(1)))
            }
            for before: String? in [nil, "", "中 ", "中　", "中\n", "中Mac", "中5", "中🙂", "中!", "é", "한", "あ", "𗀀"] {
                var punctuation = ChinesePunctuation()
                #expect(punctuation.replacement(for: symbol.rawValue, configuration: configuration, before: before) == nil)
            }
        }
    }

    @Test func smartPairsFollowOpenersAcrossLanguageChangesAndRespectExplicitStyles() {
        var punctuation = ChinesePunctuation()
        var configuration = PunctuationConfiguration()
        func type(_ key: String, after prefix: String) -> String {
            punctuation.replacement(for: key, configuration: configuration, before: prefix) ?? key
        }
        #expect(type("(", after: "中") == "（")
        #expect(type("(", after: "Mac") == "(")
        #expect(type(")", after: "汉") == ")")
        #expect(type(")", after: "Mac") == "）")
        #expect(type("[", after: "中") == "【")
        #expect(type("]", after: "Mac") == "】")
        #expect(type("\"", after: "说") == "“")
        #expect(type("'", after: "Hello") == "'")
        #expect(type("'", after: "中") == "'")
        #expect(type("\"", after: "Hello") == "”")
        #expect(type("\"", after: "Hello") == "\"")
        #expect(type("\"", after: "世界") == "\"")
        configuration.overrides[.openingBracket] = .english
        #expect(type("[", after: "中") == "[")
        #expect(type("]", after: "中") == "]")
        configuration.overrides[.closingParenthesis] = .english
        #expect(type("(", after: "中") == "（")
        #expect(type(")", after: "中") == ")")
        configuration.overrides[.slash] = .english
        #expect(type("/", after: "中") == "/")
        configuration.overrides[.slash] = nil
        #expect(type("/", after: "中") == "、")
        configuration.overrides[.period] = .chinese
        #expect(type(".", after: "Mac") == "。")
    }

    @Test func smartConfirmationUsesTheActualOutputAndSharesPairStateWithDirectTyping() {
        var punctuation = ChinesePunctuation()
        let configuration = PunctuationConfiguration()
        func confirm(_ output: String, _ key: String) -> String? {
            let selected = InputCandidate(text: output, language: .simplifiedChinese, score: 100, isMixed: true)
            let result = CompositionBoundary.resolve(text: key, selected: selected, explicitlySelected: false,
                behavior: .smart, punctuation: &punctuation, configuration: configuration)
            #expect(result.candidate == selected)
            return result.replacement
        }
        for output in ["中文Mac", "中文5", "中文 ", "中文!", "中文🙂"] {
            #expect(confirm(output, ",") == nil)
        }
        for output in ["Mac中文", "Mac。", "Mac】"] {
            #expect(confirm(output, ",") == "，")
        }
        #expect(confirm("他说", "\"") == "“")
        #expect(punctuation.replacement(for: "\"", configuration: configuration, before: "Hello") == "”")
        #expect(punctuation.replacement(for: "(", configuration: configuration, before: "中") == "（")
        #expect(confirm("你好Mac", ")") == "）")
        #expect(confirm("Hello", "[") == nil)
        #expect(confirm("中文", "]") == nil)
        #expect(confirm("中文", "(") == "（")
        punctuation = ChinesePunctuation()
        #expect(confirm("中文Mac", ")") == nil)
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
            let expected = PunctuationSymbol(rawValue: symbol)?.chinese.prefix(1)
            #expect(boundary.replacement == expected.map(String.init))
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
