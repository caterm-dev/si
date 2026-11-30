import Foundation

/// Last host update for one client/composition. Candidate deliveries resend marked
/// text only when its displayed spelling/segmentation or UTF-16 caret changes.
struct MarkedTextState {
    private(set) var text: String?
    private var selection: NSRange?
    var caretUTF16Offset: Int? { selection?.location }
    private(set) var candidateStart: CandidateAnchor?

    /// Capture only after marked-text layout. A composition and its prefix
    /// remainders keep this screen position until a full reset.
    mutating func captureCandidateStart(_ rect: CGRect, screens: [CandidatePlacement.Screen]) {
        guard candidateStart == nil else { return }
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
        if !preservingCandidateStart { candidateStart = nil }
    }
}
