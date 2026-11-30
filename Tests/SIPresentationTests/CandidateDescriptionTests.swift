import Foundation
import Testing
import SICore
import SILocalization
@testable import SIPresentation

@MainActor
struct CandidateDescriptionTests {
    @Test func unchangedCandidateRefreshesCachedLabelsWhenItsLanguageChanges() throws {
        let candidate = InputCandidate(text: "Hello e\u{301}", language: .english, score: 10, isUserPhrase: true)
        let row = CandidateRowButton()
        for language in ["en", "zh-Hans", "en"] {
            let bundle = try localizedBundle(language)
            row.configure(candidate: candidate, number: 2, selected: true, bundle: bundle)
            #expect(row.detailLabel.stringValue == L10n.text("Personal", bundle: bundle))
            #expect((row.accessibilityValue() as? String) == L10n.text("Selected", bundle: bundle))
            #expect(row.toolTip == "\(candidate.text) — \(CandidateDescription.label(for: candidate, bundle: bundle))")
            #expect(row.candidateID == candidate.id)
            #expect(row.candidateLabel.stringValue.utf8.elementsEqual(candidate.text.utf8))
            #expect(row.numberLabel.stringValue == "2" && row.isCurrent)
        }
    }

    @Test func englishLabelsRetainTheirExistingMeaning() throws {
        let bundle = try localizedBundle("en")
        let candidates = [
            InputCandidate(text: "Hello", language: .english, score: 10),
            InputCandidate(text: "你好", language: .simplifiedChinese, score: 10, consumedInputCount: 5),
            InputCandidate(text: "我deploy", language: .english, score: 10, isMixed: true),
            InputCandidate(text: "我identifier", language: .simplifiedChinese, score: 10, isMixed: true, hasLiteralSegments: true),
            InputCandidate(text: "Synthetic", language: .english, score: 10, isUserPhrase: true),
            InputCandidate(text: "Synthetic", language: .english, score: 10, isApplicationVocabulary: true),
            InputCandidate(text: "，", language: .simplifiedChinese, score: 10, punctuationLanguage: .simplifiedChinese),
            InputCandidate(text: ",", language: .english, score: 10, punctuationLanguage: .english),
            InputCandidate(text: "Exact e\u{301}", language: nil, score: 0),
        ]
        for candidate in candidates {
            #expect(CandidateDescription.label(for: candidate, bundle: bundle) == candidate.label)
        }
    }

    @Test func chineseLabelsDoNotChangeIdentityOrCommittedBytes() throws {
        let bundle = try localizedBundle("zh-Hans")
        let prefix = InputCandidate(text: "你好", language: .simplifiedChinese, score: 10, consumedInputCount: 5)
        #expect(CandidateDescription.label(for: prefix, bundle: bundle) == "前 5 个字符 · 中文（简体）")
        let candidate = InputCandidate(text: "Hello e\u{301}", language: .english, score: 10, isUserPhrase: true)
        let original = candidate
        #expect(CandidateDescription.label(for: candidate, bundle: bundle) == "个人短语 · 英文")
        #expect(candidate.id == original.id && candidate.text.utf8.elementsEqual(original.text.utf8))
        var session = InputSession()
        session.configure(languages: [])
        session.append(candidate.text)
        let literal = try #require(session.candidates.first)
        #expect(CandidateDescription.label(for: literal, bundle: bundle) == "原样输入")
        #expect(session.commitResult(literal, reason: .explicitSelection).text.utf8.elementsEqual(original.text.utf8))
    }

    private func localizedBundle(_ language: String) throws -> Bundle {
        let path = try #require(L10n.bundle.path(forResource: language, ofType: "lproj"))
        return try #require(Bundle(path: path))
    }
}

extension CandidateDescriptionTests {
    @MainActor
    @Test func spellingCorrectionIsLabeledInBothLayouts() {
        let candidate = InputCandidate(text: "你好", language: .simplifiedChinese, score: 100,
                                       isPinyinCorrection: true)
        let row = CandidateRowButton()
        for compact in [false, true] {
            row.configure(candidate: candidate, number: 1, selected: false, compact: compact)
            #expect(row.candidateLabel.stringValue == "你好")
            #expect(row.accessibilityLabel()?.contains(L10n.text("Spelling correction")) == true)
            #expect(compact ? !row.sourceIndicator.isHidden : !row.detailLabel.isHidden)
        }
    }
}
