import AppKit
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class NoteVaultSettings {
    enum Page { case home, setup, move, open, change, unlock }

    private(set) var page: Page
    private(set) var active: URL?
    private(set) var destination: URL?
    private(set) var loaded = false
    private(set) var hasLocalArchive = false
    private(set) var message: String?
    private(set) var failed = false
    var password = ""
    var newPassword = ""
    var confirmation = ""

    private var operation: Task<Void, Never>?
    private var closed = false
    private let store: NoteStore

    init(page: Page = .home, store: NoteStore = .shared) {
        self.page = page
        self.store = store
    }

    var busy: Bool { operation != nil }
    var requiresNewPassword: Bool { page == .setup || page == .change }
    var canSubmit: Bool {
        guard !closed, !busy else { return false }
        switch page {
        case .home: return false
        case .setup: return destination != nil && !newPassword.isEmpty && !confirmation.isEmpty
        case .move: return destination != nil && destination != active
        case .open: return destination != nil && !password.isEmpty
        case .change: return !password.isEmpty && !newPassword.isEmpty && !confirmation.isEmpty
        case .unlock: return !password.isEmpty
        }
    }

    func load() async {
        guard !closed, page != .unlock, !loaded else { return }
        do {
            active = try await store.currentVault()?.folder
            destination = try await store.vaultFolder()
            hasLocalArchive = try await store.hasLocalArchive()
            loaded = true
        } catch {
            report("Could not read the vault location.")
        }
    }

    func navigate(_ target: Page) {
        guard !busy, !closed else { return }
        clearPasswords()
        message = nil
        page = target
    }

    func choose(opening: Bool) {
        guard let window = NSApp.keyWindow, !closed, !busy else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = opening
        panel.canCreateDirectories = !opening
        panel.resolvesAliases = true
        panel.treatsFilePackagesAsDirectories = false
        if opening {
            panel.allowedContentTypes = [UTType(filenameExtension: "sivault", conformingTo: .package) ?? .package]
        }
        panel.message = L10n.text(opening ? "Choose a .sivault package." : "Choose a folder for your vault.")
        panel.beginSheetModal(for: window) { [weak self] result in
            guard let self, !self.closed, result == .OK, let url = panel.url else { return }
            if opening {
                guard url.pathExtension.lowercased() == "sivault" else {
                    self.report("Choose a .sivault package.")
                    return
                }
                self.navigate(.open)
                self.destination = url
            } else {
                self.message = nil
                if self.page == .home { self.navigate(.move) }
                self.destination = url.appending(path: self.active?.lastPathComponent ?? NoteVaultLocation.filename)
            }
        }
    }

    func submit(unlocked: @escaping () -> Void) {
        guard canSubmit else { return }
        if requiresNewPassword {
            guard newPassword.count >= 12, !newPassword.allSatisfy(\.isWhitespace) else {
                report("Use at least 12 characters.")
                return
            }
            guard newPassword.utf8.elementsEqual(confirmation.utf8) else {
                report("Passwords do not match.")
                return
            }
        }
        message = nil
        operation = Task {
            defer { operation = nil }
            do {
                try Task.checkCancellation()
                switch page {
                case .home: return
                case .unlock:
                    try await store.unlockVault(password: password)
                    guard !closed else { return }
                    clearPasswords()
                    unlocked()
                    return
                case .change:
                    try await store.changePassword(current: password, new: newPassword)
                case .setup, .move, .open:
                    guard let destination else { return }
                    if page == .open {
                        try await store.openVault(destination, password: password)
                    } else {
                        try await store.relocateVault(to: destination, newPassword: page == .setup ? newPassword : nil)
                    }
                }
                guard !closed else { return }
                clearPasswords()
                active = try await store.currentVault()?.folder
                hasLocalArchive = try await store.hasLocalArchive()
                destination = active
                failed = false
                message = page == .change ? "Master password updated." : "Vault ready."
                page = .home
            } catch is CancellationError {
            } catch NoteStore.Failure.invalidPassword {
                password = ""
                report("Incorrect master password or damaged vault.")
            } catch NoteStore.Failure.destinationExists {
                report("A file already exists there. Choose another folder.")
            } catch NoteStore.Failure.originalRemains {
                clearPasswords()
                active = destination
                page = .home
                report("The new location is active. Some original files could not be removed.")
            } catch {
                report("Could not access the vault. Check its location, permissions and Keychain.")
            }
        }
    }

    func returnToLocalNotes() {
        guard !busy, !closed, active != nil, hasLocalArchive else { return }
        operation = Task {
            defer { operation = nil }
            do {
                try await store.useLocalArchive()
                active = nil
                destination = try await store.vaultFolder()
                message = nil
            } catch {
                report("Could not access the vault. Check its location, permissions and Keychain.")
            }
        }
    }

    func back() async {
        navigate(.home)
        loaded = false
        await load()
    }

    func close() {
        closed = true
        operation?.cancel()
        clearPasswords()
    }

    private func clearPasswords() {
        password = ""
        newPassword = ""
        confirmation = ""
    }

    private func report(_ error: String) {
        failed = true
        message = error
    }
}
