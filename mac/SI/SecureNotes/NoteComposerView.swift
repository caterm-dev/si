import SwiftUI

struct NoteComposerView: View {
    @Bindable var composer: NoteComposer
    let viewNotes: () -> Void
    let settings: () -> Void
    let unlock: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 18) {
            HStack {
                NotesHeading(title: "New Note", subtitle: "Saved locally with encryption")
                Spacer()
                if composer.authenticating {
                    ProgressView().controlSize(.small)
                }
                Button(action: settings) {
                    Label(L10n.text("Note Settings"), systemImage: "gearshape")
                        .labelStyle(.iconOnly)
                }
                .help(L10n.text("Note Settings"))
                .disabled(composer.busy)
                Group {
                    if composer.hasVault {
                        Menu {
                            Button(L10n.text("Use Master Password…"), action: unlock)
                        } label: {
                            Label(L10n.text("View Notes"), systemImage: "rectangle.stack")
                        } primaryAction: { viewNotes() }
                    } else {
                        Button(action: viewNotes) {
                            Label(L10n.text("View Notes"), systemImage: "rectangle.stack")
                        }
                    }
                }
                .fontWeight(.medium)
                .disabled(composer.busy)
            }
            VStack(spacing: 14) {
                NoteDraftEditor(composer: composer)
                if let attachment = composer.attachment {
                    NoteAttachmentPreview(label: attachment.label, drop: attachment.drop, remove: composer.removeAttachment)
                } else {
                    NotesDropTarget(receive: composer.receive)
                }
            }
            .disabled(composer.busy)
            ComposerActions(composer: composer)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .controlSize(.large)
        .tint(NotesStyle.accent(scheme))
        .background(NotesStyle.surface)
        .environment(\.locale, L10n.locale)
        .task { await composer.refreshVault() }
        .onChange(of: composer.setupRequested) {
            if composer.setupRequested {
                composer.setupRequested = false
                settings()
            }
        }
    }
}

private struct NoteDraftEditor: View {
    @Bindable var composer: NoteComposer

    var body: some View {
        VStack(spacing: 0) {
            TextField(L10n.text("Title (optional)"), text: $composer.title)
                .textFieldStyle(.plain)
                .font(.title3.weight(.semibold))
                .autocorrectionDisabled()
                .frame(height: 44)
                .overlay(alignment: .bottom) { Divider() }
                .padding(.horizontal, 18)
            NoteEditor(text: $composer.text, editable: !composer.busy)
                .frame(minHeight: 0, maxHeight: .infinity)
                .overlay(alignment: .topLeading) {
                    if composer.text.isEmpty {
                        Text(L10n.text("Type or paste text here"))
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .padding(18)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        }
        .frame(minHeight: 0, maxHeight: .infinity)
        .background(NotesStyle.paper)
        .clipShape(.rect(cornerRadius: NotesStyle.radius))
        .overlay {
            RoundedRectangle(cornerRadius: NotesStyle.radius)
                .strokeBorder(.primary.opacity(0.12))
                .allowsHitTesting(false)
        }
        .shadow(color: .black.opacity(0.035), radius: 4, y: 2)
    }
}

private struct NoteAttachmentPreview: View {
    let label: String
    let drop: NoteDrop
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(L10n.text("Attachment"), systemImage: "paperclip")
                    .font(.headline)
                if case .files(let urls) = drop, urls.count > 1 {
                    Text(urls.count, format: .number)
                        .font(.caption.bold())
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.tint.opacity(0.12), in: .capsule)
                }
                Spacer()
                Button(L10n.text("Remove Attachment"), action: remove)
                    .controlSize(.regular)
            }
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    switch drop {
                    case .files(let urls):
                        ForEach(urls.indices, id: \.self) { index in
                            NoteFileRow(name: urls[index].lastPathComponent)
                        }
                    case .bytes(let name, let data):
                        NoteFileRow(name: name, size: data.count)
                        if label != name {
                            Text(verbatim: label).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
        .background(.tint.opacity(0.055), in: .rect(cornerRadius: NotesStyle.radius))
        .overlay {
            RoundedRectangle(cornerRadius: NotesStyle.radius)
                .strokeBorder(.tint.opacity(0.35))
                .allowsHitTesting(false)
        }
    }
}

private struct ComposerActions: View {
    let composer: NoteComposer

    var body: some View {
        HStack(spacing: 12) {
            if composer.busy && !composer.authenticating {
                Label(L10n.text("Saving…"), systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
                NotesProgress(progress: composer.progress, cancel: composer.cancel)
            } else {
                Button(action: composer.chooseFiles) {
                    Label(L10n.text("Choose Files…"), systemImage: "paperclip")
                }
                .keyboardShortcut("o")
                .disabled(composer.busy || composer.attachment != nil)
                Spacer(minLength: 0)
                if let status = composer.status {
                    if status == "Note saved" {
                        Label(L10n.text(status), systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.tint)
                    } else {
                        Label(L10n.text(status), systemImage: "exclamationmark.triangle.fill")
                            .font(.callout)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Button(L10n.text("Clear"), action: composer.clear)
                    .disabled(!composer.canClear)
                Button(action: composer.save) {
                    HStack(spacing: 12) {
                        Text(L10n.text("Save")).fontWeight(.semibold)
                        Text(verbatim: "⌘S").font(.callout).opacity(0.82).accessibilityHidden(true)
                    }
                }
                .keyboardShortcut("s")
                .buttonStyle(SaveNoteButtonStyle())
                .disabled(!composer.canSave)
            }
        }
        .frame(minHeight: 32)
    }
}

private struct SaveNoteButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 19)
            .frame(minHeight: 31)
            .foregroundStyle(.white)
            .background { Capsule().fill(NotesStyle.teal).brightness(configuration.isPressed ? -0.08 : 0) }
            .opacity(enabled ? 1 : 0.45)
            .contentShape(.capsule)
    }
}
