import AppKit
import Testing
import SIAppearance
@testable import SICore
@testable import SIPresentation

struct WordBubbleTests {
    @Test func followsWordAndFlipsAtVisibleScreenEdge() {
        let visible = CGRect(x: -900, y: 40, width: 900, height: 600)
        let card = CGRect(x: -800, y: 300, width: 480, height: 44)
        let size = CGSize(width: 260, height: 65)
        let above = CandidatePlacement.wordBubble(size: size, card: card, center: -540, visible: visible)
        #expect(above.midX == -540 && above.minY > card.maxY)
        let top = card.offsetBy(dx: 0, dy: 275)
        let below = CandidatePlacement.wordBubble(size: size, card: top, center: -40, visible: visible)
        #expect(below.maxY < top.minY && below.maxX == visible.maxX)
        let left = CandidatePlacement.wordBubble(size: size, card: card, center: -890, visible: visible)
        #expect(left.minX == visible.minX)
    }
}

extension WordBubbleTests {
    @MainActor @Test func editorTracksActiveBlockAndDismissesWithItsOwner() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 320, y: 380, width: 1, height: 20), screens: [screen]))
        let row = InputCandidate(text: "按照这个视线吧", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 6, 9, 11, 14, 18, 20], wordEnds: [2, 4, 6, 7])
        var edit = try #require(WordEditing(input: "anzhaozhegeshixianba", candidate: row, backwards: false))
        edit.move(backwards: true)
        edit.move(backwards: true)
        edit.load([InputCandidate(text: "实现", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([3, 7], wordEnds: [2])])
        var selection = CandidateSelection()
        selection.update([row, InputCandidate(text: "按照这个实现吧", language: .simplifiedChinese, score: -1),
                          InputCandidate(text: "anzhaozhegeshixianba", language: nil, score: 0)])
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        let originalFrame = panel.frame
        let originalRows = panel.list.rows
        let originalIDs = originalRows.map(\.candidateID)
        panel.showWords(edit, anchor: anchor, clientLevel: 0)
        let bubble = panel.editor
        #expect(bubble.parent === panel && !bubble.canBecomeKey && bubble.isVisible)
        #expect(bubble.frame.minY > panel.frame.maxY)
        #expect(panel.contentView === panel.list && panel.frame == originalFrame)
        #expect(panel.list.rows == originalRows && panel.list.rows.map(\.candidateID) == originalIDs)
        #expect(panel.list.rows[1].candidateLabel.stringValue == "按照这个实现吧")
        let activeRow = try #require(panel.list.rows.first { $0.candidateID == row.id })
        let active = activeRow.showWordEditing(edit)
        let end = panel.convertToScreen(activeRow.convert(active, to: nil)).midX
        #expect(abs(bubble.frame.midX - end) <= 1)
        let buttons = try #require(bubble.contentView?.subviews.compactMap { $0 as? NSButton })
        try #require(buttons.count == 2)
        var chosen: Int?
        bubble.onChoice = { _, index in chosen = index }
        buttons[1].performClick(nil)
        #expect(chosen == 1)
        if let destination = ProcessInfo.processInfo.environment["SI_WORD_EDIT_PREVIEW"] {
            for (name, view) in [("candidates", panel.list as NSView), ("bubble", try #require(bubble.contentView))] {
                view.layoutSubtreeIfNeeded()
                let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try #require(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: destination + "-" + name + ".png"))
            }
        }
        let top = try #require(CandidateAnchor(CGRect(x: 320, y: 840, width: 1, height: 20), screens: [screen]))
        panel.showWords(edit, anchor: top, clientLevel: 0)
        #expect(bubble.frame.maxY < panel.frame.minY)
        panel.releasePresentation()
        #expect(!bubble.isVisible && bubble.parent == nil && panel.contentView === panel.list)
    }

    @MainActor @Test func rapidRetargetingFinishesAtTheLatestWord() async throws {
        _ = NSApplication.shared
        // Use a standalone pair so yielding to animation frames does not take
        // ownership from another test's simulated IMK client.
        let panel = CandidatePanel()
        let bubble = panel.editor
        defer { bubble.dismiss(); panel.close() }
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 320, y: 380, width: 1, height: 20), screens: [screen]))
        let row = InputCandidate(text: "按照这个视线吧", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 6, 9, 11, 14, 18, 20], wordEnds: [2, 4, 6, 7])
        var edit = try #require(WordEditing(input: "anzhaozhegeshixianba", candidate: row, backwards: false))
        let style = CandidateStyle()
        var selection = CandidateSelection()
        selection.update([row])
        panel.list.render(selection)
        let card = try #require(CandidatePlacement.frame(preferredSize: panel.list.preferredSize, anchor: anchor))
        panel.setFrame(card, display: false)
        panel.list.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()
        bubble.show(edit, in: panel, anchor: anchor, style: style)
        let start = bubble.frame.midX
        edit.move(backwards: true)
        bubble.show(edit, in: panel, anchor: anchor, style: style)
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            #expect(abs(bubble.frame.midX - start) < 1)
        }
        edit.move(backwards: true)
        bubble.show(edit, in: panel, anchor: anchor, style: style)
        let activeRow = try #require(panel.list.rows.first)
        let active = activeRow.showWordEditing(edit)
        let end = panel.convertToScreen(activeRow.convert(active, to: nil)).midX
        for _ in 0..<50 {
            if abs(bubble.frame.midX - end) <= 1 { break }
            try await Task.sleep(for: .milliseconds(16))
        }
        #expect(bubble.frame.midX > start && abs(bubble.frame.midX - end) <= 1)
    }
    @MainActor @Test func bubbleUsesTheCandidateFontAndSelectedTextPalette() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 200, y: 400, width: 1, height: 20), screens: [screen]))
        let row = InputCandidate(text: "按照这个视线吧", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 6, 9, 11, 14, 18, 20], wordEnds: [2, 4, 6, 7])
        var selection = CandidateSelection()
        selection.update([row])
        panel.render(selection: selection)
        panel.show(at: anchor, clientLevel: 0)
        var edit = try #require(WordEditing(input: "anzhaozhegeshixianba", candidate: row, backwards: false))
        edit.load([])
        var colors = CandidateAppearance()
        colors.fontName = "Menlo-Regular"
        colors.fontSize = 24
        colors.usesCustomColors = true
        colors.selectionText = 0xFFFABC
        colors.text = 0x123456
        let style = CandidateStyle(appearance: colors)
        panel.list.applyStyle(style)
        panel.editor.show(edit, in: panel, anchor: anchor, style: style)
        let button = try #require(panel.editor.contentView?.subviews.compactMap { $0 as? CandidateRowButton }.first)
        #expect(button.candidateLabel.font == style.font)
        #expect(CandidateAppearance.rgb(try #require(button.candidateLabel.textColor)) == colors.selectionText)
        #expect(CandidateAppearance.rgb(try #require(button.numberLabel.textColor)) == colors.selectionText)
        #expect(button.isCurrent)
        panel.endEditingWords()
        #expect(panel.list.rows.first?.candidateLabel.stringValue == row.text)
    }

    @MainActor @Test func confirmingFirstLocalChoiceDoesNotSelectTheFirstMainCandidate() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 250, y: 400, width: 1, height: 20), screens: [screen]))
        let sentence = InputCandidate(text: "我不知道", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([2, 4, 7, 10], wordEnds: [1, 2, 4])
        var selection = CandidateSelection()
        selection.update([InputCandidate(text: "我不知到", language: .simplifiedChinese, score: 1), sentence])
        selection.move(by: 1)
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        var edit = try #require(WordEditing(input: "wobuzhidao", candidate: sentence, backwards: true))
        let alternative = InputCandidate(text: "指导", language: .simplifiedChinese, score: 0)
            .withDisplaySourceBoundaries([3, 6], wordEnds: [2])
        edit.load([alternative])
        var mainSelections: [String] = []
        panel.list.onSelect = { mainSelections.append($0) }
        panel.editor.onChoice = { revision, index in
            guard edit.revision == revision else { return }
            edit.choose(index)
        }
        panel.showWords(edit, anchor: anchor, clientLevel: 0)
        let firstLocal = try #require(panel.editor.contentView?.subviews.compactMap { $0 as? CandidateRowButton }.first)
        #expect(firstLocal.numberLabel.stringValue == "1")
        firstLocal.performClick(nil)
        #expect(edit.isCurrentWordConfirmed && edit.text == sentence.text && edit.evidence.isEmpty)
        #expect(mainSelections.isEmpty && selection.selected?.id == sentence.id)
        #expect(panel.list.rows[1].isCurrent && !panel.list.rows[0].isCurrent)
        edit.load([alternative])
        panel.showWords(edit, anchor: anchor, clientLevel: 0)
        let caption = try #require(panel.editor.contentView?.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(caption.stringValue == "zhi dao  ✓")
        // Obsolete buttons must not confirm a new revision after refresh.
        let revision = edit.revision
        firstLocal.performClick(nil)
        #expect(edit.revision == revision && mainSelections.isEmpty)
        let replacement = try #require(panel.editor.contentView?.subviews.compactMap { $0 as? CandidateRowButton }.last)
        replacement.performClick(nil)
        #expect(edit.text == "我不指导" && edit.evidence.count == 1)
        #expect(mainSelections.isEmpty && selection.selectedIndex == 1)
    }

}
