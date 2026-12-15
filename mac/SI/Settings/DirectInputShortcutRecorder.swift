import AppKit
import SwiftUI

struct DirectInputShortcutRecorder: NSViewRepresentable {
    let onRecord: (DirectInputShortcut) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> CaptureView {
        let view = CaptureView()
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.group)
        view.setAccessibilityLabel(L10n.text("Record English Mode Shortcut"))
        view.setAccessibilityHelp(L10n.text("Tap Control, Option, Command or Shift, or press a letter, number or punctuation key with Control, Option or Command. Escape cancels."))
        view.onRecord = onRecord
        view.onCancel = onCancel
        return view
    }

    func updateNSView(_ view: CaptureView, context: Context) {
        view.setAccessibilityLabel(L10n.text("Record English Mode Shortcut"))
        view.setAccessibilityHelp(L10n.text("Tap Control, Option, Command or Shift, or press a letter, number or punctuation key with Control, Option or Command. Escape cancels."))
        view.onRecord = onRecord
        view.onCancel = onCancel
    }

    final class CaptureView: NSView {
        var onRecord: ((DirectInputShortcut) -> Void)?
        var onCancel: (() -> Void)?
        private var modifierTap = ModifierTap(receivesOrdinaryKeyUps: true)
        override var acceptsFirstResponder: Bool { true }

        override func flagsChanged(with event: NSEvent) {
            guard let shortcut = DirectInputShortcut.singleModifierShortcut(keyCode: event.keyCode) else {
                modifierTap.cancel()
                return
            }
            if modifierTap.handle(type: event.type, keyCode: event.keyCode, modifiers: event.modifierFlags,
                                  timestamp: event.timestamp, shortcut: shortcut, mouseButtons: NSEvent.pressedMouseButtons) {
                onRecord?(shortcut)
            }
        }

        override func keyUp(with event: NSEvent) {
            _ = modifierTap.handle(type: event.type, keyCode: event.keyCode, modifiers: event.modifierFlags,
                                   timestamp: event.timestamp, shortcut: .default)
        }

        override func resignFirstResponder() -> Bool {
            modifierTap = ModifierTap(receivesOrdinaryKeyUps: true)
            return super.resignFirstResponder()
        }

        override func mouseDown(with event: NSEvent) { modifierTap.cancel(); super.mouseDown(with: event) }
        override func rightMouseDown(with event: NSEvent) { modifierTap.cancel(); super.rightMouseDown(with: event) }
        override func otherMouseDown(with event: NSEvent) { modifierTap.cancel(); super.otherMouseDown(with: event) }
        override func scrollWheel(with event: NSEvent) { modifierTap.cancel(); super.scrollWheel(with: event) }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            Task { @MainActor [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) {
            _ = modifierTap.handle(type: event.type, keyCode: event.keyCode, modifiers: event.modifierFlags,
                                   timestamp: event.timestamp, shortcut: .default)
            if event.keyCode == 53 { onCancel?(); return }
            if let shortcut = DirectInputShortcut.recording(event) { onRecord?(shortcut); return }
            if event.keyCode == 48 { super.keyDown(with: event) }
        }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self else { return false }
            keyDown(with: event)
            return true
        }
    }
}
