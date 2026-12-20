import SwiftUI

struct NoteEditor: NSViewRepresentable {
    @Binding var text: String
    let editable: Bool

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let editor = scroll.documentView as? NSTextView else { return scroll }
        scroll.drawsBackground = false
        editor.drawsBackground = false
        editor.isRichText = false
        editor.importsGraphics = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.isGrammarCheckingEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isAutomaticTextCompletionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        if #available(macOS 15, *) { editor.writingToolsBehavior = .none }
        editor.textContainerInset = NSSize(width: 13, height: 18)
        editor.font = .preferredFont(forTextStyle: .title3)
        editor.allowsUndo = true
        editor.delegate = context.coordinator
        Task { @MainActor [weak editor] in
            guard let editor, let window = editor.window else { return }
            window.makeFirstResponder(editor)
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = scroll.documentView as? NSTextView else { return }
        editor.setAccessibilityLabel(L10n.text("Type or paste text here"))
        editor.isEditable = editable
        if !editor.string.utf8.elementsEqual(text.utf8) {
            editor.string = text
            context.coordinator.undo.removeAllActions()
            editor.setSelectedRange(NSRange(location: text.utf16.count, length: 0))
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        let editor = scroll.documentView as? NSTextView
        editor?.delegate = nil
        editor?.string = ""
        coordinator.undo.removeAllActions()
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        let undo = UndoManager()
        let text: Binding<String>
        init(text: Binding<String>) { self.text = text }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            text.wrappedValue = editor.string
        }
    }
}
