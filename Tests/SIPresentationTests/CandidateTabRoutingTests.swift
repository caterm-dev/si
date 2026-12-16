import AppKit
import Testing
import SICore
@testable import SIPresentation

@MainActor
struct CandidateTabRoutingTests {
    @Test func visiblePendingAndHiddenWindowsRouteTabsByOwnership() throws {
        _ = NSApplication.shared
        let panel = CandidatePanel()
        defer { panel.releasePresentation(); panel.close() }
        let tab = try event()
        let backTab = try event(.shift)
        #expect(!panel.ownsTab(tab))
        panel.claimPresentation()
        #expect(!panel.ownsTab(tab))
        let screen = CandidatePlacement.Screen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                              visibleFrame: CGRect(x: 0, y: 40, width: 1440, height: 835))
        let anchor = try #require(CandidateAnchor(CGRect(x: 200, y: 400, width: 1, height: 20), screens: [screen]))
        var selection = CandidateSelection()
        // A literal has no editable alignment. Tab still belongs to this visible window.
        selection.update([InputCandidate(text: "ExactInput", language: nil, score: 0)])
        panel.render(selection: selection)
        panel.show(at: anchor, clientLevel: 0)
        #expect(panel.ownsTab(tab) && panel.ownsTab(backTab))
        for modifiers: NSEvent.ModifierFlags in [.command, .control, .option, [.control, .shift]] {
            #expect(!panel.ownsTab(try event(modifiers)))
        }
        panel.holdForCandidateUpdate()
        #expect(panel.ownsTab(tab) && panel.ownsTab(backTab))
        panel.orderOut(nil)
        #expect(!panel.ownsTab(tab) && !panel.ownsTab(backTab))
        panel.show(at: anchor, clientLevel: 0) // Pending candidates cannot reopen the panel.
        #expect(!panel.ownsTab(tab))
        let next = CandidatePanel()
        defer { next.releasePresentation(); next.close() }
        next.claimPresentation()
        #expect(!panel.ownsTab(tab))
    }

    private func event(_ modifiers: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
            timestamp: 1, windowNumber: 0, context: nil, characters: "\t", charactersIgnoringModifiers: "\t",
            isARepeat: false, keyCode: 48))
    }
}
