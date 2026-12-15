import AppKit
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct CandidateWidthTests {
    @Test(arguments: ["", " about the project tomorrow"])
    func longSentenceAlternativesRemainSelectableAsAvailableWidthShrinks(suffix: String) throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let sentences = ["I want to call 有", "I want to call 又", "I want to call you", "I want to call 由"]
            .map { $0 + suffix }
        let candidates = sentences.enumerated().map { index, text in
            InputCandidate(text: text, language: .english, score: 100 - index,
                           isMixed: index != 2, lexicalTokenCount: 5)
        }
        let literal = InputCandidate(text: "iwanttocallyou" + suffix.replacingOccurrences(of: " ", with: ""),
                                     language: nil, score: 0)
        var selection = CandidateSelection()
        selection.update(candidates + [literal])
        #expect(selection.candidates == candidates + [literal])
        let expectedIDs = selection.candidates.map(\.id)
        let measure = CandidateListView()
        for expanded in [false, true] {
            selection.setExpanded(expanded)
            // The shorter phrase fits two choices even at the 480-point minimum.
            for count in suffix.isEmpty ? [3, 2, 3] : [3, 2, 1, 3] {
                var trial = selection
                trial.setPageSize(count)
                measure.render(trial)
                let anchor = try makeAnchor(availableWidth: measure.candidateContentWidth.rounded(.up))
                panel.fit(selection: &selection, at: anchor)
                panel.show(at: anchor, clientLevel: 0)
                #expect(selection.visiblePageSize == count)
                #expect(selection.candidates.map(\.id) == expectedIDs)
                #expect(panel.frame.maxX <= anchor.screen.visibleFrame.maxX)
                selection.move(by: 2 - selection.selectedIndex)
                panel.fit(selection: &selection, at: anchor)
                let number = selection.selectedIndex % selection.visiblePageSize + 1
                #expect(selection.candidate(number: number)?.text == sentences[2])
                let row = try #require(panel.list.rows.first { $0.candidateID == candidates[2].id })
                var clicked: String?
                panel.list.onSelect = { clicked = $0 }
                row.performClick(nil)
                #expect(clicked == selection.candidate(number: number)?.id)
                #expect(row.accessibilityLabel()?.contains(sentences[2]) == true)
                try snapshot(panel.list, name: "sentences-\(suffix.isEmpty ? "short" : "long")-\(expanded ? "expanded" : "compact")-\(count)")
            }
        }
    }

    @Test(arguments: [false, true])
    func visibleRefreshFitsCurrentTextBeforeDeferredPositioning(expanded: Bool) throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let anchor = try makeAnchor(availableWidth: 1300)
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: "我", language: .simplifiedChinese, score: 100, lexicalTokenCount: 1)])
        selection.setExpanded(expanded)
        panel.fit(selection: &selection, at: anchor)
        #expect(!panel.isVisible)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.frame.width == 480)

        for length in [3, 2, 1, 3] {
            let candidates = (0..<9).map {
                InputCandidate(text: String(repeating: "我知道", count: length) + String($0),
                               language: .simplifiedChinese, score: 100 - $0, lexicalTokenCount: 1)
            }
            selection.update(candidates)
            selection.setExpanded(expanded)
            // Host caret geometry is resolved later. AppKit can paint the visible
            // panel between this synchronous refresh and the deferred show call.
            panel.fit(selection: &selection, at: anchor)
            panel.list.layoutSubtreeIfNeeded()
            #expect(panel.isVisible)
            #expect(panel.frame.minX == 100 && panel.frame.maxY == 395)
            #expect(panel.frame.maxX <= anchor.screen.visibleFrame.maxX)
            #expect(panel.frame.width >= panel.list.candidateContentWidth)
            for row in panel.list.rows {
                #expect(row.candidateLabel.frame.width >= row.candidateLabel.intrinsicContentSize.width)
            }
            try snapshot(panel.list, name: "refresh-\(expanded ? "expanded" : "compact")-\(length)")
        }
    }

    @Test func thePanelReducesSixChoicesDownToOneBeforeTruncating() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        var selection = CandidateSelection()
        selection.update(longChoices())
        let expectedIDs = selection.candidates.map(\.id)
        let measure = CandidateListView()
        for count in stride(from: 6, through: 1, by: -1) {
            var trial = selection
            trial.setPageSize(count)
            measure.render(trial)
            let available = measure.candidateContentWidth.rounded(.up)
            let anchor = try makeAnchor(availableWidth: available)
            panel.fit(selection: &selection, at: anchor)
            panel.show(at: anchor, clientLevel: 0)
            #expect(selection.visiblePageSize == count)
            #expect(panel.list.rows.count == count)
            #expect(selection.candidates.map(\.id) == expectedIDs)
            #expect(panel.frame.minX == 100 && panel.frame.maxY == 395)
            #expect(panel.frame.maxX <= anchor.screen.visibleFrame.maxX + 0.001)
            for (index, row) in panel.list.rows.enumerated() {
                #expect(row.numberLabel.stringValue == String(index + 1))
                #expect(row.candidateID == selection.candidate(number: index + 1)?.id)
                #expect(row.frame.maxX <= panel.list.expandButton.frame.minX)
                #expect(row.candidateLabel.frame.width >= row.candidateLabel.intrinsicContentSize.width)
            }
            if [6, 3, 1].contains(count) { try snapshot(panel.list, name: "compact-\(count)") }
        }
        let wide = try makeAnchor(availableWidth: 12000)
        panel.fit(selection: &selection, at: wide)
        #expect(selection.visiblePageSize == 6)
    }

    @Test func expandedRowsNumbersAndMouseClicksUseTheReducedColumnCount() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        var selection = CandidateSelection()
        selection.update(longChoices())
        selection.setExpanded(true)
        selection.move(by: 4)
        let chosen = try #require(selection.selected)
        var trial = selection
        trial.setPageSize(3)
        let measure = CandidateListView()
        measure.render(trial)
        let anchor = try makeAnchor(availableWidth: measure.candidateContentWidth.rounded(.up))
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(selection.visiblePageSize == 3 && selection.selected == chosen)
        #expect(panel.list.rows.count == selection.displayedRange.count)
        #expect(panel.frame.maxX <= anchor.screen.visibleFrame.maxX + 0.001)
        var clicked: String?
        panel.list.onSelect = { clicked = $0 }
        for (index, row) in zip(selection.displayedRange, panel.list.rows) {
            #expect(row.numberLabel.stringValue == String(index % 3 + 1))
            #expect(row.isKeyboardRow == selection.visibleRange.contains(index))
            #expect(row.accessibilityHelp() != nil)
            row.performClick(nil)
            #expect(clicked == selection.candidates[index].id)
            if row.isKeyboardRow { #expect(clicked == selection.candidate(number: index % 3 + 1)?.id) }
            if index >= 3 {
                let column = panel.list.rows[index % 3]
                #expect(row.frame.minX == column.frame.minX && row.frame.width == column.frame.width)
            }
        }
        #expect(selection.candidates.last?.isLiteral == true)
        try snapshot(panel.list, name: "expanded-3")
    }

    @Test func oneOversizedChoiceKeepsItsExactTextAndFitsTheRemainingWidth() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let text = String(repeating: "Synthetic long candidate ", count: 12)
        let candidate = InputCandidate(text: text, language: .english, score: 100, lexicalTokenCount: 1)
        var selection = CandidateSelection()
        selection.update([candidate] + choices())
        let anchor = try makeAnchor(availableWidth: 150)
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(selection.visiblePageSize == 1 && panel.list.rows.count == 1)
        #expect(panel.frame.width == 480 && panel.frame.minX == 100)
        let row = try #require(panel.list.rows.first)
        #expect(row.candidateLabel.frame.width < row.candidateLabel.intrinsicContentSize.width)
        #expect(row.candidateLabel.stringValue.utf8.elementsEqual(text.utf8))
        #expect(row.toolTip?.contains(text) == true && row.accessibilityLabel()?.contains(text) == true)
        #expect(selection.candidate(number: 1)?.text == text)
        try snapshot(panel.list, name: "oversized-1")
    }

    @Test func aShortCandidateKeepsTheMinimumWidthEvenAtTheRightEdge() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: "一", language: .simplifiedChinese, score: 1, lexicalTokenCount: 1)])
        for (available, expected) in [(1300.0, 480.0), (900.0, 480.0), (300.0, 480.0), (1.0, 480.0)] {
            let anchor = try makeAnchor(availableWidth: available)
            panel.fit(selection: &selection, at: anchor)
            panel.show(at: anchor, clientLevel: 0)
            #expect(abs(panel.frame.width - CGFloat(expected)) < 0.001)
            #expect(panel.frame.minX == 100)
            try snapshot(panel.list, name: "minimum-480-\(Int(available))")
        }
    }

    @Test func aShortSingleCandidateDoesNotReserveFiveEmptyColumns() {
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: "一", language: .simplifiedChinese, score: 1, lexicalTokenCount: 1)])
        let view = CandidateListView()
        #expect(view.fittingPageSize(for: selection, maximumWidth: 100) == 6)
    }

    @Test func windowRoundingDoesNotOverflowFractionalRemainingWidth() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: String(repeating: "Synthetic long candidate ", count: 12),
                                         language: .english, score: 100, lexicalTokenCount: 1)])
        let anchor = try makeAnchor(availableWidth: 1001.5)
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.frame.maxX <= anchor.screen.visibleFrame.maxX)
    }

    private func longChoices() -> [InputCandidate] {
        (0..<9).map { InputCandidate(text: String(repeating: "候选文字", count: 24) + String($0),
                                     language: .simplifiedChinese, score: 100 - $0, lexicalTokenCount: 1) }
            + [InputCandidate(text: "Exact_Bytes", language: nil, score: 0)]
    }

    private func choices() -> [InputCandidate] {
        (0..<9).map { InputCandidate(text: "候选文字\($0)", language: .simplifiedChinese,
                                     score: 100 - $0, lexicalTokenCount: 1) }
            + [InputCandidate(text: "Exact_Bytes", language: nil, score: 0)]
    }

    private func makeAnchor(availableWidth: CGFloat) throws -> CandidateAnchor {
        let width = max(580, 100 + availableWidth)
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: width, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 40, width: width, height: 835))
        return try #require(CandidateAnchor(CGRect(x: width - availableWidth, y: 400, width: 1, height: 20), screens: [screen]))
    }

    private func snapshot(_ view: CandidateListView, name: String) throws {
        guard let prefix = ProcessInfo.processInfo.environment["SI_ADAPTIVE_SNAPSHOT_PATH"] else { return }
        for style in [NSAppearance.Name.aqua, .darkAqua] {
            view.appearance = try #require(NSAppearance(named: style))
            view.layoutSubtreeIfNeeded()
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                view.cacheDisplay(in: view.bounds, to: bitmap)
            }
            let data = try #require(bitmap.representation(using: .png, properties: [:]))
            let suffix = style == .aqua ? "light" : "dark"
            try data.write(to: URL(filePath: "\(prefix).\(name).\(suffix).png"))
        }
    }
}
