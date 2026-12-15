import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

/// Last host update for one client/composition. Candidate deliveries resend marked
/// text only when its displayed spelling/segmentation or UTF-16 caret changes.
struct MarkedTextState {
    private(set) var text: String?
    private var selection: NSRange?
    private var lastPresentation: MarkedTextPresentation?
    var caretUTF16Offset: Int? { selection?.location }
    private(set) var candidateStart: CandidateAnchor?

    mutating func presentation(buffer: String, cursor: Int, candidates: [InputCandidate],
                               isAwaitingCandidates: Bool) -> MarkedTextPresentation {
        let presentation = MarkedTextPresentation(buffer: buffer, cursor: cursor, candidates: candidates,
                                                 previous: isAwaitingCandidates ? lastPresentation : nil)
        lastPresentation = presentation
        return presentation
    }

    /// Keep the latest post-layout sample of inline offset zero. Each panel update
    /// resamples it; unavailable geometry must not leave an obsolete position visible.
    mutating func updateCandidateStart(_ rect: CGRect, screens: [CandidatePlacement.Screen]) {
        candidateStart = CandidateAnchor(rect, screens: screens)
    }

    mutating func resetCandidateStart() {
        candidateStart = nil
    }

    mutating func shouldSend(_ text: String, selection: NSRange) -> Bool {
        guard self.selection != selection || self.text?.utf8.elementsEqual(text.utf8) != true else { return false }
        self.text = text
        self.selection = selection
        return true
    }

    mutating func reset(preservingCandidateStart: Bool = false) {
        text = nil
        selection = nil
        lastPresentation = nil
        if !preservingCandidateStart { candidateStart = nil }
    }
}
