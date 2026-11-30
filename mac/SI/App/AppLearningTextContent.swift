import ApplicationServices
import Foundation

/// Some native static-text providers expose their displayed text as an accessible name rather
/// than AXValue. Never use this name fallback for editable fields or other control roles.
enum AppLearningTextContent {
    static func read(role: String, attribute: (String) throws -> CFTypeRef?) rethrows -> String {
        let value = string(try attribute(kAXValueAttribute as String))
        guard role == kAXStaticTextRole as String,
              value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return value }
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
            let text = string(try attribute(name as String))
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return text }
        }
        return value
    }

    private static func string(_ value: CFTypeRef?) -> String {
        if let value = value as? String { return value }
        return (value as? NSAttributedString)?.string ?? ""
    }
}
