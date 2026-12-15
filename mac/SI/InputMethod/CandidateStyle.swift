import AppKit
#if SWIFT_PACKAGE
import SIAppearance
#endif

@MainActor
struct CandidateStyle {
    let appearance: CandidateAppearance
    let font: NSFont

    init(appearance: CandidateAppearance = CandidateAppearance()) {
        self.appearance = appearance.validated
        font = appearance.font
    }

    var background: NSColor { appearance.usesCustomColors ? CandidateAppearance.color(appearance.background) : Self.background }
    var text: NSColor { appearance.usesCustomColors ? CandidateAppearance.color(appearance.text) : .labelColor }
    var secondaryText: NSColor { appearance.usesCustomColors ? text : .secondaryLabelColor }
    var indicatorText: NSColor { appearance.usesCustomColors ? text : .tertiaryLabelColor }
    var selection: NSColor { appearance.usesCustomColors ? CandidateAppearance.color(appearance.selection) : .controlAccentColor }
    var selectionText: NSColor { appearance.usesCustomColors ? CandidateAppearance.color(appearance.selectionText) : .alternateSelectedControlTextColor }
    var activeRow: NSColor { selection.withAlphaComponent(0.04) }
    var outline: NSColor {
        Self.usesHighContrast ? text.withAlphaComponent(0.6)
            : appearance.usesCustomColors ? text.withAlphaComponent(0.2) : NSColor.separatorColor.withAlphaComponent(0.25)
    }
    var rowHeight: CGFloat { max(Self.rowHeight, ceil(font.ascender - font.descender + font.leading) + 6) }
    static let background = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.13, green: 0.135, blue: 0.15, alpha: 1)
            : NSColor(srgbRed: 1, green: 0.995, blue: 0.985, alpha: 1)
    }
    static var usesHighContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    static let rowHeight: CGFloat = 28
}
