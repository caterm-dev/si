import AppKit
#if SWIFT_PACKAGE
import SICore
import SILocalization
#endif

/// Both cards stay nonactivating. The host continues to own the marked spelling.
@MainActor
final class WordEditorPanel: NSPanel {
    private let bubble = WordCard(frame: .zero)
    private var motion: Task<Void, Never>?
    private(set) var pageSize = 6
    var onChoice: ((UUID, Int) -> Void)?
    var onBlock: ((UUID, Range<Int>) -> Void)?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        contentView = bubble
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }

    func dismiss() {
        motion?.cancel()
        parent?.removeChildWindow(self)
        orderOut(nil)
        bubble.subviews = []
    }

    func show(_ edit: WordEditing, in panel: CandidatePanel, anchor: CandidateAnchor, style: CandidateStyle) {
        let visible = anchor.screen.visibleFrame
        guard let row = panel.list.rows.first(where: { $0.candidateID == edit.candidateID }) else { dismiss(); return }
        let height = style.rowHeight
        let card = panel.frame
        let activeRect = row.showWordEditing(edit)
        row.onWord = onBlock
        let localRect = row.convert(activeRect, to: nil)
        let center = panel.convertToScreen(localRect).midX
        let revision = edit.revision

        appearance = panel.appearance
        level = panel.level
        bubble.prepare(style)
        let caption = NSFont.systemFont(ofSize: 12, weight: .medium)
        let reading = edit.reading + (edit.isCurrentWordConfirmed ? "  ✓" : "")
        let cap = max(1, min(visible.width, max(340, card.width)))
        let measurement = CandidateRowButton()
        measurement.applyStyle(style)
        let width = edit.choices.map { choice in
            measurement.configure(candidate: choice, number: 6, selected: false, compact: true)
            return measurement.preferredWidth
        }.max() ?? (measure(String(edit.characters[edit.range]), font: style.font) + 40)
        pageSize = max(1, min(6, Int((cap - 12) / width)))
        let start = edit.selected / pageSize * pageSize
        let count = min(pageSize, edit.choices.count - start)
        let cell = min(width, cap - 12)
        // Keep the card steady while a new lookup is pending and across partial last pages.
        let rowWidth = count == 0 && isVisible ? frame.width : CGFloat(min(pageSize, edit.choices.count)) * cell + 12
        let size = CGSize(width: min(cap, max(100, measure(reading, font: caption) + 28, rowWidth)),
                          height: height + 32)
        let target = CandidatePlacement.wordBubble(size: size, card: card, center: center,
                                                   visible: visible)
        let label = NSTextField(labelWithString: reading)
        if edit.isCurrentWordConfirmed {
            label.setAccessibilityLabel(edit.reading + ", " + L10n.text("Word confirmed. Press Space to insert the sentence."))
        }
        label.font = caption
        label.textColor = style.secondaryText
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        label.frame = CGRect(x: 6, y: height + 9, width: size.width - 12, height: 17)
        bubble.addSubview(label)
        if count == 0 {
            let pending = NSTextField(labelWithString: "…")
            pending.alignment = .center
            pending.textColor = style.secondaryText
            pending.frame = CGRect(x: 6, y: 8, width: size.width - 12, height: height)
            bubble.addSubview(pending)
        }
        for i in 0..<count {
            let index = start + i
            let left = (size.width - CGFloat(count) * cell) / 2 + CGFloat(i) * cell
            let button = CandidateRowButton()
            button.applyStyle(style)
            button.configure(candidate: edit.choices[index], number: i + 1, selected: edit.selected == index, compact: true)
            button.frame = CGRect(x: left, y: 6, width: cell, height: height)
            button.tag = index
            button.target = self
            button.action = #selector(choose(_:))
            bubble.addSubview(button)
        }
        displayedRevision = revision
        moveBubble(to: target, visible: visible)
        if parent == nil { panel.addChildWindow(self, ordered: .above) }
        if !isVisible { orderFrontRegardless() }
    }

    private var displayedRevision: UUID?
    @objc private func choose(_ sender: CandidateRowButton) {
        guard let revision = displayedRevision, bubble.subviews.contains(sender) else { return }
        onChoice?(revision, sender.tag)
    }

    private func measure(_ text: String, font: NSFont) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    // Retarget from the current position, including when the asynchronous results
    // change the bubble width mid-flight. Never animate between different screens.
    private func moveBubble(to target: CGRect, visible: CGRect) {
        motion?.cancel()
        let start = frame.midX
        guard frame.width > 0, isVisible, visible.contains(frame), abs(frame.minY - target.minY) < 1,
              abs(start - target.midX) > 1, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            setFrame(target, display: true)
            return
        }
        let began = ProcessInfo.processInfo.systemUptime
        motion = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / 0.14)
                let center = target.midX + (start - target.midX) * pow(1 - t, 3)
                var rect = target
                rect.origin.x = min(max(visible.minX, center - rect.width / 2), visible.maxX - rect.width)
                self?.setFrame(rect, display: true)
                if t == 1 { break }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }
}

final class WordCard: NSView {
    private var style = CandidateStyle()

    func prepare(_ style: CandidateStyle) {
        self.style = style
        subviews = []
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        setAccessibilityLabel(L10n.text("SI candidates"))
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        style.background.setFill()
        bounds.fill()
        style.outline.setStroke()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 12, yRadius: 12).stroke()
    }

}
