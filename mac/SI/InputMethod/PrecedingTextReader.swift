import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

enum PrecedingTextReader {
    struct Capture {
        let text: String?
    }

    /// Missing context does not make the key a passthrough. Only a superseded
    /// input event prevents composition from continuing with unavailable context.
    static func capture(isCurrent: () -> Bool, canContinue: () -> Bool,
                        selection: () -> NSRange, markedRange: () -> NSRange,
                        text: (NSRange) -> String?) -> Capture? {
        let prefix = read(isCurrent: isCurrent, selection: selection, markedRange: markedRange, text: text)
        let contextIsCurrent = isCurrent()
        // isCurrent may call the host and service another key/focus callback.
        guard canContinue() else { return nil }
        return Capture(text: contextIsCurrent ? prefix : nil)
    }

    /// Read a bounded committed suffix without interpreting or rewriting its text.
    static func read(isCurrent: () -> Bool, selection: () -> NSRange, markedRange: () -> NSRange,
                     utf16Limit: Int = CandidateEngine.precedingTextUTF16Limit,
                     text: (NSRange) -> String?) -> String? {
        guard isCurrent(), utf16Limit > 0 else { return nil }
        let selected = selection()
        guard isCurrent(), selected.location >= 0, selected.location != NSNotFound, selected.length >= 0,
              selected.length <= Int.max - selected.location else { return nil }
        let marked = markedRange()
        guard isCurrent(), marked.location == NSNotFound || marked.length == 0 else { return nil }
        if selected.location == 0 {
            guard selection() == selected, isCurrent(), markedRange() == marked, isCurrent() else { return nil }
            return ""
        }
        let length = min(selected.location, utf16Limit)
        let range = NSRange(location: selected.location - length, length: length)
        guard var prefix = text(range), isCurrent(), prefix.utf16.count == range.length,
              selection() == selected, isCurrent(), markedRange() == marked, isCurrent() else { return nil }
        prefix.makeContiguousUTF8()
        return prefix
    }
}
