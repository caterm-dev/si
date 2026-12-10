import AppKit
import Testing
import SICore
import SIAppearance
@testable import SIPresentation

@MainActor
struct CandidateAppearanceTests {
    @Test(arguments: [false, true])
    func customFontAndColorsRefreshRetainedRowsAndPendingCard(expanded: Bool) throws {
        _ = NSApplication.shared
        let name = "SI.CandidateCustomizationTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppearanceSettings(defaults: defaults)
        let panel = CandidatePanel(appearanceSettings: settings)
        defer { panel.releasePresentation() }
        panel.claimPresentation()
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 860))
        let anchor = try #require(CandidateAnchor(CGRect(x: 50, y: 600, width: 1, height: 20), screens: [screen]))
        var selection = CandidateSelection()
        selection.update([
            InputCandidate(text: "你好", language: .simplifiedChinese, score: 100, lexicalTokenCount: 1),
            InputCandidate(text: "Hello", language: .english, score: 99, lexicalTokenCount: 1),
            InputCandidate(text: "Keep_Bytes e\u{301}", language: nil, score: 0),
        ])
        selection.setExpanded(expanded)
        panel.fit(selection: &selection, at: anchor, prediction: "Synthetic continuation")
        panel.show(at: anchor, clientLevel: 0)
        let originalHeight = panel.frame.height
        let rows = panel.list.rows
        let ids = rows.map(\.candidateID)
        let texts = rows.map { Array($0.candidateLabel.stringValue.utf8) }
        var custom = CandidateAppearance()
        custom.fontName = "Menlo-Regular"
        custom.fontSize = 32
        custom.usesCustomColors = true
        custom.background = 0x102030
        custom.text = 0xEEDDCC
        custom.selection = 0x884422
        custom.selectionText = 0xFFFFFF
        settings.candidateAppearance = custom
        #expect(panel.list.rows == rows)
        #expect(panel.frame.height > originalHeight)
        #expect(panel.list.predictionButton.font == custom.font)
        for row in rows {
            #expect(row.candidateLabel.font == custom.font)
            let color = row.isCurrent ? custom.selectionText : custom.text
            #expect(CandidateAppearance.rgb(try #require(row.candidateLabel.textColor)) == color)
            #expect(row.candidateLabel.frame.height >= row.candidateLabel.intrinsicContentSize.height)
            #expect(row.candidateLabel.frame.minY >= 0 && row.candidateLabel.frame.maxY <= row.bounds.height)
        }
        let style = CandidateStyle(appearance: custom)
        #expect(CandidateAppearance.rgb(style.background) == custom.background)
        #expect(CandidateAppearance.rgb(style.selection) == custom.selection)
        #expect(!panel.canBecomeKey && panel.ownsPresentation && selection.isExpanded == expanded)
        let bitmap = try #require(panel.list.bitmapImageRepForCachingDisplay(in: panel.list.bounds))
        panel.list.cacheDisplay(in: panel.list.bounds, to: bitmap)
        let scale = CGFloat(bitmap.pixelsWide) / panel.list.bounds.width
        let background = try #require(bitmap.colorAt(x: Int(3 * scale), y: bitmap.pixelsHigh / 2))
        // AppKit's cache uses the display profile; allow color-management rounding.
        let actual = try #require(background.usingColorSpace(.sRGB))
        let expected = CandidateAppearance.color(custom.background)
        #expect(abs(actual.redComponent - expected.redComponent) < 0.08)
        #expect(abs(actual.greenComponent - expected.greenComponent) < 0.08)
        #expect(abs(actual.blueComponent - expected.blueComponent) < 0.08)
        if let directory = ProcessInfo.processInfo.environment["SI_APPEARANCE_SNAPSHOT_DIRECTORY"] {
            let location = URL(filePath: directory)
            try FileManager.default.createDirectory(at: location, withIntermediateDirectories: true)
            let file = location.appendingPathComponent("custom-\(expanded ? "expanded" : "compact").png")
            try #require(bitmap.representation(using: .png, properties: [:])).write(to: file)
        }
        var clicked: String?
        panel.list.onSelect = { clicked = $0 }
        rows[1].performClick(nil)
        #expect(clicked == ids[1])
        panel.holdForCandidateUpdate()
        settings.candidateAppearance.fontSize = 24
        #expect(panel.list.isUpdatingCandidates && rows.allSatisfy { !$0.isEnabled })
        #expect(panel.list.rows.map(\.candidateID) == ids)
        #expect(rows.map { Array($0.candidateLabel.stringValue.utf8) } == texts)
        rows[0].performClick(nil)
        #expect(clicked == ids[1])
        settings.candidateAppearance = CandidateAppearance()
        #expect(rows.allSatisfy { $0.candidateLabel.font == NSFont.systemFont(ofSize: 15) && !$0.isEnabled })
        panel.fit(selection: &selection, at: anchor)
        #expect(panel.list.rows.allSatisfy { $0.isEnabled })
        #expect(panel.list.rows.map(\.candidateID) == ids)
    }

    @Test(arguments: [false, true])
    func widerFontRefitsPagesWithoutChangingSelectionOrCommitIdentity(expanded: Bool) throws {
        _ = NSApplication.shared
        let name = "SI.CandidateFontPagingTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppearanceSettings(defaults: defaults)
        settings.candidateAppearance.fontSize = 12
        let panel = CandidatePanel(appearanceSettings: settings)
        defer { panel.onCandidateAppearanceChange = nil; panel.releasePresentation() }
        panel.claimPresentation()
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 530, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 0, width: 530, height: 860))
        let anchor = try #require(CandidateAnchor(CGRect(x: 50, y: 600, width: 1, height: 20), screens: [screen]))
        var selection = CandidateSelection()
        selection.update(["strawberryblueberry", "watermelonraspberry", "blackberrypineapple", "blueberrystrawberry", "pineapplewatermelon", "raspberryblackberry"]
            .enumerated().map { index, text in
                InputCandidate(text: text, language: .english, score: 100 - index, lexicalTokenCount: 1)
            })
        selection.move(by: 4)
        selection.setExpanded(expanded)
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        let count = selection.visiblePageSize
        let selected = try #require(selection.selected)
        let ids = selection.candidates.map(\.id)
        panel.onCandidateAppearanceChange = { panel.fit(selection: &selection, at: anchor) }
        settings.candidateAppearance.fontSize = 32
        #expect(selection.visiblePageSize < count)
        #expect(selection.selected == selected && selection.candidates.map(\.id) == ids)
        #expect(selection.isExpanded == expanded)
        let row = try #require(panel.list.rows.first { $0.isCurrent })
        let number = selection.selectedIndex % selection.visiblePageSize + 1
        #expect(row.numberLabel.stringValue == String(number))
        #expect(selection.candidate(number: number)?.id == selected.id)
        var clicked: String?
        panel.list.onSelect = { clicked = $0 }
        row.performClick(nil)
        #expect(clicked == selected.id)
        #expect(panel.frame.maxX <= screen.visibleFrame.maxX)
    }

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
