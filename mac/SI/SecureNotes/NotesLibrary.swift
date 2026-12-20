import AppKit
import Observation

/// One authenticated window session. Discard all UI state when it locks.
@MainActor
@Observable
final class NotesLibrary {
    private(set) var notes: [SecureNote] = []
    private(set) var failure: String?
    private(set) var progress = Progress(totalUnitCount: -1)
    var selection: UUID?

    private var operation: Task<Void, Never>?
    private var closed = false
    private let store: NoteStore

    init(store: NoteStore = .shared) { self.store = store }

    var selected: SecureNote? { notes.first { $0.id == selection } }
    var busy: Bool { operation != nil }

    func load() {
        run {
            self.notes = try await self.store.load()
            self.selection = self.notes.first?.id
        }
    }

    func delete(_ selected: SecureNote) {
        guard selection == selected.id else { return }
        run {
            self.notes = try await self.store.update(selected, delete: true)
            self.selection = self.notes.first?.id
        }
    }

    func export(_ note: SecureNote) {
        guard let window = NSApp.keyWindow, !closed, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L10n.text("Choose a folder for an unencrypted copy.")
        panel.beginSheetModal(for: window) { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            self.run(exporting: true) {
                try await self.store.export(note.id, to: url, progress: self.progress)
            }
        }
    }

    func cancel() { operation?.cancel() }

    func close() {
        closed = true
        cancel()
        clearContents()
    }

    private func clearContents() {
        notes = []
        selection = nil
        failure = nil
    }

    private func run(exporting: Bool = false, _ action: @escaping @MainActor () async throws -> Void) {
        guard !closed, !busy else { return }
        failure = nil
        progress = Progress(totalUnitCount: -1)
        operation = Task {
            defer {
                if closed { clearContents() }
                operation = nil
            }
            do {
                try Task.checkCancellation()
                try await action()
            } catch is CancellationError {
            } catch NoteAttachment.Problem.capacity {
                failure = "Not enough disk space."
            } catch NoteAttachment.Problem.unsupported {
                failure = "Use readable files with unique names. Folders and links are unsupported."
            } catch {
                failure = exporting ? "Could not export this attachment." : "Cannot access notes. Check Keychain and storage limits."
            }
        }
    }
}
