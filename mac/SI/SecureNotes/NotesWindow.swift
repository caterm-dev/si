import SwiftUI
import LocalAuthentication

@MainActor
final class NotesWindow: NSObject, NSWindowDelegate {
    static let shared = NotesWindow()
    private var window: NSWindow?
    private var authentication: LAContext?

    func open(text: String? = nil, drop: NoteDrop? = nil) {
        NSApp.setActivationPolicy(.accessory)
        NSApp.activate(ignoringOtherApps: true)
        authentication?.invalidate()
        window?.close()
        let context = LAContext()
        authentication = context
        Task {
            defer { if authentication === context { authentication = nil } }
            guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication,
                localizedReason: L10n.text("Open Secure Notes"))) == true,
                  authentication === context else { return }
            let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.title = L10n.text("Secure Notes")
            panel.delegate = self
            panel.contentViewController = NSHostingController(rootView: NotesView(
                draft: text.map { SecureNote(id: UUID(), date: Date(), text: $0) }, drop: drop))
            window = panel
            panel.center()
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let panel = notification.object as? NSWindow, panel === window, panel.attachedSheet == nil { panel.close() }
    }

    func windowWillClose(_ notification: Notification) {
        window?.delegate = nil
        window?.contentViewController = nil
        window = nil
    }
}

private struct NotesView: View {
    @State var draft: SecureNote?
    @State var drop: NoteDrop?
    @State private var notes: [SecureNote] = []
    @State private var operation: Task<Void, Never>?
    @State private var progress = Progress(totalUnitCount: -1)
    @State private var busy = false
    @State private var failure: String?
    @State private var pendingDelete: UUID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let draft {
                Text(L10n.text(drop == nil ? "Save this text?" : "Save an encrypted copy?")).font(.headline)
                if drop != nil {
                    Text(L10n.text("Original files stay in place. Folders are unsupported."))
                        .font(.callout).foregroundStyle(.secondary)
                }
                ScrollView { Text(verbatim: draft.text).frame(maxWidth: .infinity, alignment: .leading) }
                Button(L10n.text("Save")) { update(draft) }.keyboardShortcut(.defaultAction).disabled(busy)
            } else if notes.isEmpty && !busy && failure == nil {
                ContentUnavailableView(L10n.text("Secure Notes"), systemImage: "lock.doc",
                    description: Text(L10n.text("Drag text or files onto the menu bar lock to save it.")))
            } else {
                List(notes) { note in
                    VStack(alignment: .leading) {
                        HStack {
                            Text(note.date.formatted()).foregroundStyle(.secondary)
                            Spacer()
                            if let bytes = note.attachmentBytes {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary))
                                Button(L10n.text("Export…")) { export(note) }
                            }
                            if pendingDelete == note.id {
                                Button(L10n.text("Cancel")) { pendingDelete = nil }
                                Button(L10n.text("Delete Permanently"), role: .destructive) { update(note) }
                            } else {
                                Button(L10n.text("Delete")) { pendingDelete = note.id }
                            }
                        }
                        Text(verbatim: note.text).textSelection(.enabled)
                    }.padding(.vertical, 8)
                }.buttonStyle(.borderless).disabled(busy)
            }
            if busy {
                HStack {
                    ProgressView(progress).controlSize(.small)
                    if operation != nil {
                        Button(L10n.text("Cancel")) { operation?.cancel() }
                    }
                }
            } else if draft == nil {
                let bytes = notes.reduce(0) { $0 + ($1.attachmentBytes ?? 0) }
                LabeledContent(L10n.text("Attachment storage"),
                    value: ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary))
                    .foregroundStyle(.secondary)
            }
            if let failure { Text(L10n.text(failure)).foregroundStyle(.red) }
            Spacer(minLength: 0)
            Button(L10n.text("Lock")) { NSApp.keyWindow?.close() }.keyboardShortcut(.cancelAction)
        }
        .onDisappear { operation?.cancel() }
        .padding(20)
        .frame(minWidth: 420, minHeight: 320)
        .task {
            guard draft == nil else { return }
            busy = true
            do { notes = try await NoteStore.shared.load() } catch { failure = "Cannot access notes. Check Keychain and storage limits." }
            busy = false
        }
    }

    private func export(_ note: SecureNote) {
        guard let window = NSApp.keyWindow else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L10n.text("Choose a folder for an unencrypted copy.")
        panel.beginSheetModal(for: window) { result in
            guard result == .OK, let url = panel.url else { return }
            busy = true
            failure = nil
            progress = Progress(totalUnitCount: -1)
            operation = Task {
                defer { busy = false; operation = nil }
                do { try await NoteStore.shared.export(note.id, to: url, progress: progress) }
                catch is CancellationError { }
                catch NoteAttachment.Problem.capacity { failure = "Not enough disk space." }
                catch { failure = "Could not export this attachment." }
            }
        }
    }

    private func update(_ note: SecureNote) {
        busy = true
        failure = nil
        let delete = draft == nil
        progress = Progress(totalUnitCount: -1)
        operation = Task {
            defer { busy = false; operation = nil }
            do {
                notes = try await NoteStore.shared.update(note, delete: delete, drop: drop, progress: progress)
                pendingDelete = nil
                draft = nil
                drop = nil
            } catch is CancellationError {
            } catch NoteAttachment.Problem.capacity {
                failure = "Not enough disk space."
            } catch NoteAttachment.Problem.unsupported {
                failure = "Use readable files with unique names. Folders and links are unsupported."
            } catch { failure = "Cannot access notes. Check Keychain and storage limits." }
        }
    }
}
