import AppKit
import Testing
import SICore
import SIAppearance
@testable import SIPresentation

@MainActor
struct CandidateAppearanceTests {
    @Test(arguments: [false, true])
    func retainedPanelFollowsAppearanceWithoutChangingCandidateState(expanded: Bool) throws {
        let application = NSApplication.shared
        let name = "SI.CandidateAppearanceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppearanceSettings(defaults: defaults)
        let panel = CandidatePanel(appearanceSettings: settings)
        defer { panel.releasePresentation() }
        panel.claimPresentation()
        var selection = CandidateSelection()
        let words = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta", "Theta", "Iota", "Kappa", "Lambda", "Mu"]
        selection.update(words.map { InputCandidate(text: $0, language: .english, score: 100, lexicalTokenCount: 1) } + [
            InputCandidate(text: "你好 Hello e\u{301}", language: .english, score: 100, isMixed: true),
            InputCandidate(text: "你好", language: .simplifiedChinese, score: 100, lexicalTokenCount: 1),
            InputCandidate(text: "，", language: .simplifiedChinese, score: 100, punctuationLanguage: .simplifiedChinese),
            InputCandidate(text: "Keep_Bytes e\u{301}", language: nil, score: 0),
        ])
        #expect(selection.candidates.count > CandidateSelection.pageSize)
        selection.setExpanded(expanded)
        selection.move(by: 2)
        panel.render(selection: selection, prediction: "Synthetic continuation")
        panel.setContentSize(panel.list.preferredSize)
        panel.list.layoutSubtreeIfNeeded()
        let frame = panel.frame
        let rows = panel.list.rows
        #expect(rows.count == (expanded ? selection.candidates.count : CandidateSelection.pageSize))
        let labels = rows.map { ($0.candidateID, $0.candidateLabel.stringValue, $0.numberLabel.stringValue, $0.isCurrent) }
        let selected = selection.selected?.id
        var backgrounds: [InterfaceAppearance: CGFloat] = [:]

        for mode in [InterfaceAppearance.light, .dark, .system] {
            settings.appearance = mode
            let expected = mode.appKitAppearance ?? application.effectiveAppearance
            #expect(panel.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expected.bestMatch(from: [.aqua, .darkAqua]))
            #expect(mode != .system || panel.appearance == nil)
            #expect(panel.list.rows == rows && panel.frame == frame)
            #expect(selection.selected?.id == selected && selection.isExpanded == expanded)
            #expect(!panel.canBecomeKey && panel.ownsPresentation)
            for (row, original) in zip(rows, labels) {
                #expect(row.candidateID == original.0 && row.candidateLabel.stringValue.utf8.elementsEqual(original.1.utf8))
                #expect(row.numberLabel.stringValue == original.2 && row.isCurrent == original.3)
                #expect(row.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expected.bestMatch(from: [.aqua, .darkAqua]))
            }
            let bitmap = try #require(panel.list.bitmapImageRepForCachingDisplay(in: panel.list.bounds))
            panel.list.effectiveAppearance.performAsCurrentDrawingAppearance {
                panel.list.cacheDisplay(in: panel.list.bounds, to: bitmap)
            }
            let scale = CGFloat(bitmap.pixelsWide) / panel.list.bounds.width
            let color = try #require(bitmap.colorAt(x: Int(3 * scale), y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
            backgrounds[mode] = (color.redComponent + color.greenComponent + color.blueComponent) / 3
            if let directory = ProcessInfo.processInfo.environment["SI_APPEARANCE_SNAPSHOT_DIRECTORY"] {
                let location = URL(filePath: directory)
                try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
                let file = location.appendingPathComponent("\(expanded ? "expanded" : "compact")-\(mode.rawValue).png")
                try #require(bitmap.representation(using: .png, properties: [:])).write(to: file)
            }
        }
        #expect(try #require(backgrounds[.light]) > 0.9)
        #expect(try #require(backgrounds[.dark]) < 0.3)
    }
}
