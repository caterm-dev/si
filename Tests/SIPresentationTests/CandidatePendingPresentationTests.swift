import AppKit
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct CandidatePendingPresentationTests {
    @Test(arguments: [false, true], [NSAppearance.Name.aqua, .darkAqua])
    func pendingEditsKeepTheVisibleCardAndBlockObsoleteActions(expanded: Bool, appearance: NSAppearance.Name) throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.appearance = NSAppearance(named: appearance)
        panel.claimPresentation()
        let anchor = try makeAnchor()
        var selection = CandidateSelection()
        selection.update(choices("Before"))
        selection.setExpanded(expanded)
        panel.fit(selection: &selection, at: anchor, prediction: "Synthetic prediction")
        panel.show(at: anchor, clientLevel: 0)
        let frame = panel.frame
        let rows = panel.list.rows
        let rowFrames = rows.map(\.frame)
        let rowText = rows.map { $0.candidateLabel.stringValue }
        let colors = rows.map { $0.candidateLabel.textColor }
        var chosen: String?
        var predictions = 0
        var expansions = 0
        panel.list.onSelect = { chosen = $0 }
        panel.list.onSelectPrediction = { predictions += 1 }
        panel.list.onToggleExpansion = { expansions += 1 }
        try snapshot(panel.list, name: "published-\(expanded)-\(appearance.rawValue)")

        for _ in 0..<3 {
            panel.holdForCandidateUpdate()
            #expect(panel.isVisible && panel.frame == frame)
            #expect(panel.list.isUpdatingCandidates)
            #expect(zip(rows, panel.list.rows).allSatisfy { $0 === $1 })
            #expect(panel.list.rows.map(\.frame) == rowFrames)
            #expect(panel.list.rows.map { $0.candidateLabel.stringValue } == rowText)
            #expect(panel.list.rows.map { $0.candidateLabel.textColor } == colors)
            #expect(panel.list.rows.allSatisfy { !$0.isEnabled })
            for row in rows {
                sendAction(row)
                _ = row.accessibilityPerformPress()
            }
            sendAction(panel.list.predictionButton)
            sendAction(panel.list.expandButton)
            #expect(chosen == nil && predictions == 0 && expansions == 0)
        }
        try snapshot(panel.list, name: "pending-\(expanded)-\(appearance.rawValue)")

        selection.update(choices("Current"))
        selection.setExpanded(expanded)
        panel.fit(selection: &selection, at: anchor)
        #expect(panel.isVisible && !panel.list.isUpdatingCandidates)
        #expect(panel.list.rows.map(\.candidateID) == selection.displayedRange.map { selection.candidates[$0].id })
        #expect(panel.list.rows.allSatisfy { $0.isEnabled })
        let current = try #require(panel.list.rows.first)
        sendAction(current)
        #expect(chosen == selection.candidates.first?.id)
        chosen = nil
        if let retired = rows.first { sendAction(retired) }
        #expect(chosen == nil)
        try snapshot(panel.list, name: "current-\(expanded)-\(appearance.rawValue)")
    }

    @Test func pendingWithoutPublishedChoicesDoesNotShowAnOldCard() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let anchor = try makeAnchor()
        panel.holdForCandidateUpdate()
        panel.show(at: anchor, clientLevel: 0)
        #expect(!panel.isVisible)
        var selection = CandidateSelection()
        selection.update(choices("Current"))
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.isVisible && !panel.list.isUpdatingCandidates)
        panel.holdForCandidateUpdate()
        panel.releasePresentation()
        panel.show(at: anchor, clientLevel: 0)
        #expect(!panel.isVisible && !panel.ownsPresentation)
        panel.claimPresentation()
        panel.show(at: anchor, clientLevel: 0)
        #expect(!panel.isVisible)
    }

    private func choices(_ prefix: String) -> [InputCandidate] {
        (0..<12).map {
            InputCandidate(text: "\(prefix) \($0)", language: .english, score: 100 - $0, lexicalTokenCount: 1)
        }
    }

    private func sendAction(_ button: NSButton) {
        // Exercise even a queued control action without a nested click-animation run loop.
        if let action = button.action { NSApp.sendAction(action, to: button.target, from: button) }
    }

    private func makeAnchor() throws -> CandidateAnchor {
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        return try #require(CandidateAnchor(CGRect(x: 100, y: 400, width: 1, height: 20), screens: [screen]))
    }

    private func snapshot(_ view: CandidateListView, name: String) throws {
        guard let prefix = ProcessInfo.processInfo.environment["SI_PENDING_SNAPSHOT_PATH"] else { return }
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.effectiveAppearance.performAsCurrentDrawingAppearance {
            view.cacheDisplay(in: view.bounds, to: bitmap)
        }
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: "\(prefix)-\(name).png"))
    }
}
