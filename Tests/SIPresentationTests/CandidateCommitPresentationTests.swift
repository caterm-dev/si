import AppKit
import Testing
@testable import SICore
@testable import SIPresentation

@MainActor
struct CandidateCommitPresentationTests {
    @Test(arguments: [false, true])
    func clearingRetiresPublishedAndPendingControls(awaitingCandidates: Bool) throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let anchor = try makeAnchor()
        var selection = CandidateSelection()
        selection.update((0..<12).map {
            InputCandidate(text: "Synthetic \($0)", language: .english, score: 100 - $0, lexicalTokenCount: 1)
        })
        selection.setExpanded(true)
        selection.move(by: 2)
        panel.fit(selection: &selection, at: anchor, prediction: "Synthetic prediction")
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.isVisible)
        let retiredRows = panel.list.rows
        var chosen: String?
        var predictionCount = 0
        var expansionCount = 0
        panel.list.onSelect = { chosen = $0 }
        panel.list.onSelectPrediction = { predictionCount += 1 }
        panel.list.onToggleExpansion = { expansionCount += 1 }
        if awaitingCandidates { panel.holdForCandidateUpdate() }

        selection.update([])
        panel.clear()
        #expect(!panel.isVisible && panel.ownsPresentation)
        #expect(selection.selected == nil && selection.candidates.isEmpty && !selection.isExpanded)
        #expect(panel.list.rows.isEmpty && !panel.list.isUpdatingCandidates)
        #expect(panel.list.predictionButton.isHidden && panel.list.predictionButton.title.isEmpty)
        for row in retiredRows { sendAction(row) }
        sendAction(panel.list.predictionButton)
        sendAction(panel.list.expandButton)
        #expect(chosen == nil && predictionCount == 0 && expansionCount == 0)

        // A late placement or a renewed ownership claim cannot resurrect submitted rows.
        panel.show(at: anchor, clientLevel: 0)
        panel.releasePresentation()
        panel.claimPresentation()
        panel.show(at: anchor, clientLevel: 0)
        #expect(!panel.isVisible && panel.list.rows.isEmpty)

        let fresh = InputCandidate(text: "Fresh synthetic choice", language: .english, score: 100, lexicalTokenCount: 1)
        selection.update([fresh])
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.isVisible && panel.list.rows.map(\.candidateID) == [fresh.id])
        for row in retiredRows { sendAction(row) }
        #expect(chosen == nil)
        sendAction(try #require(panel.list.rows.first))
        #expect(chosen == fresh.id)
    }

    @Test(arguments: [false, true])
    func submissionRejectsOldResultsAndOnlyRemainderCanReopenPanel(prefix: Bool) throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        panel.claimPresentation()
        let anchor = try makeAnchor()
        var session = InputSession(candidateGeneration: .deferred)
        session.append(prefix ? "nihaopengyou" : "nihao")
        let request = try #require(session.pendingCandidateRequest)
        let preview = request.generatePreview()
        let final = request.generate()
        #expect(session.accept(preview) == true)
        var selection = CandidateSelection()
        selection.update(session.candidates)
        let candidate = try #require(selection.candidates.first {
            $0.text == "你好" && (prefix ? $0.consumedInputCount == 5 : $0.consumedInputCount == nil)
        })
        panel.fit(selection: &selection, at: anchor)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.isVisible)

        let commit = session.commitResult(candidate, reason: .explicitSelection)
        selection.update([])
        panel.clear()
        #expect(commit.text == "你好" && commit.input == "nihao")
        #expect(commit.remainingInput == (prefix ? "pengyou" : ""))
        #expect(session.buffer == commit.remainingInput)
        #expect(session.accept(preview) == false)
        #expect(session.accept(final) == false)
        panel.show(at: anchor, clientLevel: 0)
        #expect(!panel.isVisible && panel.list.rows.isEmpty)

        if prefix {
            let remainder = try #require(session.pendingCandidateRequest).generate()
            #expect(session.accept(remainder) == true)
            selection.update(session.candidates)
            panel.fit(selection: &selection, at: anchor)
            panel.show(at: anchor, clientLevel: 0)
            #expect(panel.isVisible && selection.selected?.text == "朋友")
            #expect(panel.list.rows.map(\.candidateID) == selection.displayedRange.map { selection.candidates[$0].id })
        } else {
            #expect(session.candidates.isEmpty && session.pendingCandidateRequest == nil)
        }
    }

    private func makeAnchor() throws -> CandidateAnchor {
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                               visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        return try #require(CandidateAnchor(CGRect(x: 100, y: 400, width: 1, height: 20), screens: [screen]))
    }

    private func sendAction(_ button: NSButton) {
        if let action = button.action { NSApp.sendAction(action, to: button.target, from: button) }
    }
}
