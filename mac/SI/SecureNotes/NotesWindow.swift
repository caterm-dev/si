import LocalAuthentication
import SwiftUI

@MainActor
final class NotesWindow: NSObject, NSWindowDelegate {
    static let shared = NotesWindow()
    private var window: NSWindow?
    private var authentication: LAContext?
    private var focusTimeout: Task<Void, Never>?
    private var library: NotesLibrary?
    private var settings: NoteVaultSettings?
    private var requestingSettings = false
    private var composer: NoteComposer?

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(lock),
            name: NSApplication.didResignActiveNotification, object: NSApp)
        NotificationCenter.default.addObserver(self, selector: #selector(applicationBecameActive),
            name: NSApplication.didBecomeActiveNotification, object: NSApp)
        NotificationCenter.default.addObserver(self, selector: #selector(updateTitle),
            name: InterfaceLanguageSettings.didChange, object: InterfaceLanguageSettings.shared)
    }

    func open() {
        NSApp.setActivationPolicy(.accessory)
        if window == nil {
            let panel = SecureNotesPanel(contentRect: NSRect(x: 0, y: 0, width: 780, height: 520),
                                 styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                 backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isRestorable = false
            panel.tabbingMode = .disallowed
            panel.contentMinSize = NSSize(width: 620, height: 420)
            panel.delegate = self
            window = panel
            updateTitle()
            composer = NoteComposer()
            showComposer()
            panel.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    @objc private func updateTitle() {
        window?.title = L10n.text("Secure Notes")
    }

    private func show(_ view: some View) {
        guard let window else { return }
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        host.view.frame = window.contentLayoutRect
        window.contentViewController = host
    }

    private func showComposer() {
        guard let composer else { return }
        show(NoteComposerView(composer: composer, viewNotes: { self.authenticate(settings: false) },
                              settings: { self.authenticate(settings: true) },
                              unlock: { self.presentSettings(.unlock) }))
    }

    private func authenticate(settings: Bool) {
        guard let window, let composer, !composer.busy, library == nil, authentication == nil else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        let context = LAContext()
        requestingSettings = settings
        authentication = context
        composer.status = nil
        composer.authenticating = true
        Task {
            let granted = try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: L10n.text(settings ? "Manage your secure vault" : "View saved notes"))
            guard authentication === context, self.window === window else { return }
            guard granted == true, window.isVisible, !window.isMiniaturized else {
                failAuthentication()
                return
            }

            // The system password panel can return success before either focus callback.
            // Only this verified request may wait for focus, and only briefly.
            focusTimeout = Task {
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard authentication === context else { return }
                failAuthentication()
            }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            presentIfReady()
        }
    }

    @objc private func applicationBecameActive() {
        guard focusTimeout != nil else { return }
        window?.makeKeyAndOrderFront(nil)
        presentIfReady()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        presentIfReady()
    }

    private func presentIfReady() {
        guard focusTimeout != nil, let window, window.isVisible, !window.isMiniaturized,
              NSApp.isActive, window.isKeyWindow else { return }
        let manage = requestingSettings
        cancelAuthentication()
        if manage { presentSettings(.home) } else { presentLibrary() }
    }

    private func presentSettings(_ page: NoteVaultSettings.Page) {
        guard settings == nil, library == nil, composer?.busy == false else { return }
        let session = NoteVaultSettings(page: page)
        settings = session
        show(NoteVaultSettingsView(settings: session, back: lock) { [weak self, weak session] in
            guard let self, let session, self.settings === session, self.window?.isKeyWindow == true,
                  NSApp.isActive else { return }
            session.close()
            self.settings = nil
            self.presentLibrary()
        })
    }

    private func presentLibrary() {
        let library = NotesLibrary()
        self.library = library
        show(NotesView(library: library, back: lock))
    }

    private func failAuthentication() {
        cancelAuthentication()
        composer?.status = "Could not open saved notes. Try again."
    }

    // Keep a drop destination available without keeping the unlocked view behind it.
    @objc private func lock() {
        if focusTimeout != nil { failAuthentication() }
        guard library != nil || settings != nil else { return }
        settings?.close()
        settings = nil
        library?.close()
        library = nil
        (window?.attachedSheet as? NSOpenPanel)?.cancel(nil)
        showComposer()
    }

    func windowDidResignKey(_ notification: Notification) {
        if window?.attachedSheet == nil { lock() }
    }

    func windowWillMiniaturize(_ notification: Notification) {
        cancelAuthentication()
        lock()
    }

    func windowWillClose(_ notification: Notification) {
        cancelAuthentication()
        library?.close()
        library = nil
        settings?.close()
        settings = nil
        composer?.close()
        composer = nil
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
    }

    private func cancelAuthentication() {
        focusTimeout?.cancel()
        focusTimeout = nil
        composer?.authenticating = false
        authentication?.invalidate()
        authentication = nil
    }
}

// The accessory app has no Edit menu. Route standard shortcuts only to the focused draft editor.
final class SecureNotesPanel: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let editor = firstResponder as? NSTextView, editor.isEditable,
              event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else {
            return super.performKeyEquivalent(with: event)
        }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "a": editor.selectAll(nil)
        case "c": editor.copy(nil)
        case "v": editor.pasteAsPlainText(nil)
        case "x": editor.cut(nil)
        case "z": editor.undoManager?.undo()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}
