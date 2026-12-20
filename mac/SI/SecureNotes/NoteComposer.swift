import AppKit
import Observation

/// Only the current unsaved input is available on the unauthenticated page.
@MainActor
@Observable
final class NoteComposer {
    var title = "" {
        didSet {
            if title != oldValue { status = nil }
        }
    }
    var text = "" {
        didSet { status = nil }
    }
    var status: String?
    var authenticating = false
    var setupRequested = false
    private(set) var hasVault = false

    func refreshVault() async {
        hasVault = (try? await store.currentVault()) != nil
    }

    private(set) var attachment: (label: String, drop: NoteDrop)?
    private(set) var progress = Progress(totalUnitCount: -1)
    private var operation: Task<Void, Never>?
    private var closed = false
    private let store: NoteStore

    init(store: NoteStore = .shared) { self.store = store }

    var busy: Bool { authenticating || operation != nil }
    var canClear: Bool {
        !closed && !busy && (!title.isEmpty || !text.isEmpty || attachment != nil)
    }

    var canSave: Bool {
        !closed && !busy && (attachment != nil || text.contains { !$0.isWhitespace })
    }

    func receive(_ value: String, drop: NoteDrop?) {
        guard !closed, !busy else { return }
        status = nil
        if let drop {
            guard attachment == nil else {
                status = "Remove the current attachment before adding another."
                return
            }
            attachment = (value, drop)
        } else {
            if !text.isEmpty && !text.hasSuffix("\n") { text.append("\n") }
            text.append(value)
        }
    }

    func chooseFiles() {
        guard let window = NSApp.keyWindow, !closed, !busy, attachment == nil else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, !panel.urls.isEmpty else { return }
            self?.receive(panel.urls.map(\.lastPathComponent).joined(separator: "\n"), drop: .files(panel.urls))
        }
    }

    func removeAttachment() {
        guard !busy else { return }
        attachment = nil
        status = nil
    }

    func clear() {
        guard !busy else { return }
        resetDraft()
    }

    private func resetDraft() {
        title = ""
        text = ""
        attachment = nil
    }

    func save() {
        guard canSave else { return }
        let draftTitle = title
        let content = text.isEmpty ? (attachment?.label ?? "") : text
        let drop = attachment?.drop
        status = nil
        progress = Progress(totalUnitCount: -1)
        operation = Task {
            defer { operation = nil }
            do {
                try Task.checkCancellation()
                try await store.append(text: content, title: draftTitle, drop: drop, progress: progress)
                guard !closed else { return }
                resetDraft()
                status = "Note saved"
            } catch is CancellationError {
            } catch NoteStore.Failure.setupRequired {
                setupRequested = true
            } catch NoteAttachment.Problem.capacity {
                status = "Not enough disk space."
            } catch NoteAttachment.Problem.unsupported {
                status = "Use readable files with unique names. Folders and links are unsupported."
            } catch {
                status = "Cannot access notes. Check Keychain and storage limits."
            }
        }
    }

    func cancel() { operation?.cancel() }

    func close() {
        closed = true
        cancel()
        resetDraft()
    }
}
