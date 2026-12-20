import SwiftUI

struct NoteVaultSettingsView: View {
    @Bindable var settings: NoteVaultSettings
    let back: () -> Void
    let unlocked: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var title: String {
        switch settings.page {
        case .home: "Note Settings"
        case .setup: "Set Up Vault"
        case .open: "Open Vault"
        case .move: "Move Vault"
        case .change: "Change Master Password"
        case .unlock: "Unlock Notes"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                NotesHeading(title: title, subtitle: "Encrypted vault • No server required")
                Spacer()
                Button(action: goBack) {
                    Label(L10n.text(settings.page == .home || settings.page == .unlock ?
                                    "Back to New Note" : "Note Settings"), systemImage: "chevron.left")
                }
                .keyboardShortcut(.cancelAction)
                .disabled(settings.busy)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if settings.page == .home {
                        home
                    } else {
                        form
                    }
                }
                .disabled(settings.busy)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if settings.busy {
                    ProgressView().controlSize(.small)
                    Text(L10n.text("Working…")).foregroundStyle(.secondary)
                } else if let message = settings.message {
                    Label(L10n.text(message), systemImage: settings.failed ? "exclamationmark.triangle" : "checkmark.circle")
                        .foregroundStyle(settings.failed ? Color.red : NotesStyle.accent(scheme))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if settings.page != .home {
                    Button(L10n.text(settings.page == .unlock ? "View Notes" : title)) {
                        settings.submit(unlocked: unlocked)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!settings.canSubmit)
                }
            }
            .frame(minHeight: 32)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .controlSize(.large)
        .background(NotesStyle.surface)
        .tint(NotesStyle.accent(scheme))
        .environment(\.locale, L10n.locale)
        .task { await settings.load() }
    }

    private func goBack() {
        if settings.page == .home || settings.page == .unlock {
            back()
        } else {
            Task { await settings.back() }
        }
    }

    @ViewBuilder private var home: some View {
        if settings.loaded {
            if let active = settings.active {
                location(active, editable: true)
                if settings.hasLocalArchive {
                    Button(L10n.text("Return to Previous Local Notes"), action: settings.returnToLocalNotes)
                }
                card {
                    row("Master Password", "Use your password to unlock this vault on another Mac.", "key.fill") {
                        Button(L10n.text("Change Password…")) { settings.navigate(.change) }
                    }
                }
            } else {
                card {
                    row("Set Up Vault", "Protect existing notes and attachments with a master password.", "lock.shield.fill") {
                        Button(L10n.text("Set Up Vault")) { settings.navigate(.setup) }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        card {
            row("Open Vault", "Switch to another .sivault package without merging notes.", "folder.fill") {
                Button(L10n.text("Open Vault…")) { settings.choose(opening: true) }
            }
        }
    }

    @ViewBuilder private var form: some View {
        if let destination = settings.destination, [.open, .move, .setup].contains(settings.page) {
            location(destination, editable: settings.page != .open)
        }
        if settings.page == .move {
            Text(L10n.text("After verification, SI will use the new location and remove the original vault."))
                .foregroundStyle(.secondary)
        } else {
            card {
                if settings.page != .setup {
                    SecureField(L10n.text(settings.page == .change ? "Current Master Password" : "Master Password"),
                                text: $settings.password)
                }
                if settings.requiresNewPassword {
                    SecureField(L10n.text("New Master Password"), text: $settings.newPassword)
                    SecureField(L10n.text("Confirm Master Password"), text: $settings.confirmation)
                    Text(L10n.text("Use at least 12 characters. Keep the password safe. You need it to open a copy on another Mac."))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if settings.page == .open {
                    Text(L10n.text("This Mac will remember the vault key in Keychain for future saves."))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func location(_ url: URL, editable: Bool) -> some View {
        card {
            HStack(spacing: 14) {
                icon("folder.fill")
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text("Save Location")).font(.headline)
                    Text(verbatim: url.path(percentEncoded: false))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(url.path)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if editable {
                    Button(L10n.text("Choose Folder…")) { settings.choose(opening: false) }
                }
            }
        }
    }

    private func row(_ title: String, _ detail: String, _ symbol: String,
                     @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            icon(symbol)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(title)).font(.headline)
                Text(L10n.text(detail)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            action()
        }
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol)
            .font(.title2)
            .foregroundStyle(.tint)
            .frame(width: 36, height: 36)
            .background(.tint.opacity(0.1), in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }

    private func card(@ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(NotesStyle.paper, in: .rect(cornerRadius: NotesStyle.radius))
            .overlay {
                RoundedRectangle(cornerRadius: NotesStyle.radius)
                    .strokeBorder(.primary.opacity(0.10))
                    .allowsHitTesting(false)
            }
    }
}
