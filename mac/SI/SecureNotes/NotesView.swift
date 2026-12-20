import SwiftUI

struct NotesView: View {
    @Bindable var library: NotesLibrary
    let back: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                NotesHeading(title: "Saved Notes", subtitle: "Notes hide when you switch windows")
                Spacer()
                Button(action: back) {
                    Label(L10n.text("Back to New Note"), systemImage: "chevron.left")
                }
                .keyboardShortcut(.cancelAction)
                .controlSize(.large)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 16)
            Divider()
            HStack(spacing: 0) {
                NotesSidebar(library: library)
                    .frame(width: 232)
                    .disabled(library.busy)
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    if let note = library.selected {
                        NoteDetail(library: library, note: note)
                            .id(note.id)
                            .disabled(library.busy)
                    } else if !library.busy, library.failure == nil {
                        ContentUnavailableView(L10n.text(library.notes.isEmpty ? "No notes yet" : "Select a note"),
                                               systemImage: "note.text")
                    } else {
                        Spacer()
                    }
                    if library.busy {
                        NotesProgress(progress: library.progress, cancel: library.cancel)
                    }
                    if let failure = library.failure {
                        Label(L10n.text(failure), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(NotesStyle.paper)
            }
        }
        .background(NotesStyle.surface)
        .tint(NotesStyle.accent(scheme))
        .environment(\.locale, L10n.locale)
        .onAppear(perform: library.load)
    }
}

private struct NotesSidebar: View {
    @Bindable var library: NotesLibrary

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            List(library.notes, selection: $library.selection) { note in
                HStack(spacing: 10) {
                    Image(systemName: note.attachmentBytes == nil ? "note.text" : "paperclip")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .frame(width: 30, height: 34)
                        .background(.tint.opacity(0.1), in: .rect(cornerRadius: 7))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: note.listTitle)
                            .font(.headline)
                            .lineLimit(1)
                        Text(note.date, format: .dateTime.year().month().day().hour().minute())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 4)
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .padding(.vertical, 6)
            .accessibilityLabel(L10n.text("Secure Notes"))
            Divider()
            let bytes = library.notes.reduce(0) { $0 + ($1.attachmentBytes ?? 0) }
            HStack {
                Label(L10n.text("Attachment storage"), systemImage: "internaldrive")
                Spacer()
                Text(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary))
                    .monospacedDigit()
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .padding(14)
        }
    }
}

private struct NoteDetail: View {
    let library: NotesLibrary
    let note: SecureNote
    @State private var confirmingDeletion = false

    var body: some View {
        HStack {
            if confirmingDeletion {
                Spacer()
                Button(L10n.text("Cancel")) { confirmingDeletion = false }
                Button(L10n.text("Delete Permanently"), role: .destructive) { library.delete(note) }
                    .tint(.red)
            } else {
                Text(note.date, format: .dateTime.year().month().day().hour().minute())
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: copyText) {
                    Label(L10n.text("Copy"), systemImage: "doc.on.doc")
                }
                Button { confirmingDeletion = true } label: {
                    Label(L10n.text("Delete"), systemImage: "trash")
                        .labelStyle(.iconOnly)
                        .foregroundStyle(.red)
                }
                .help(L10n.text("Delete"))
            }
        }
        Divider()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let title = note.title {
                    Text(verbatim: title)
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                }
                Text(verbatim: note.text)
                    .font(.title3)
                    .lineSpacing(6)
            }
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        if let bytes = note.attachmentBytes {
            HStack(spacing: 12) {
                if let files = note.files, files.count > 1 {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(files.indices, id: \.self) { index in
                                NoteFileRow(name: files[index].name, size: files[index].size)
                            }
                        }
                    }
                    .frame(height: 80)
                } else {
                    NoteFileRow(name: note.files?.first?.name ?? L10n.text("Attachment"),
                                size: note.files?.first?.size ?? bytes)
                }
                Spacer()
                Button { library.export(note) } label: {
                    Label(L10n.text("Export…"), systemImage: "square.and.arrow.up")
                }
            }
            .padding(12)
            .background(.tint.opacity(0.06), in: .rect(cornerRadius: 12))
        }
    }

    private func copyText() {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(note.text, forType: .string)
    }
}
