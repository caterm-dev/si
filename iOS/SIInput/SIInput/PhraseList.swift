import SwiftUI
import UniformTypeIdentifiers
import SICore

struct PhraseList: View {
    @Binding var phrases: [UserPhrase]
    @State private var adding = false
    @State private var clearing = false
    @State private var importing = false
    @State private var exporting = false
    @State private var transferError = false
    @State private var importTask: Task<Void, Never>?

    var body: some View {
        List {
            Section {
                Button("Add Phrase", systemImage: "plus") { adding = true }
                    .disabled(phrases.count >= UserDictionary.maximumEntries)
            } footer: {
                Text("Save up to 1,000 phrases. Pin a phrase to prioritize its exact spelling. Swipe left to delete.")
            }
            Section {
                Button("Import Phrases", systemImage: "square.and.arrow.down") { importing = true }
                Button("Export Phrases", systemImage: "square.and.arrow.up") { exporting = true }
                    .disabled(phrases.isEmpty)
            } footer: {
                Text("Import adds new entries from SI JSON files. Exported files contain personal text.")
            }
            ForEach(phrases) { phrase in
                NavigationLink {
                    PhraseEditor(phrases: $phrases, entry: phrase)
                } label: {
                    VStack(alignment: .leading) {
                        Text(phrase.text)
                        HStack(spacing: 4) {
                            Text(phrase.input)
                            Text("·")
                            Text(LocalizedStringKey(phrase.language.displayName))
                            if phrase.isPinned { Text("· Pinned") }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onDelete { phrases.remove(atOffsets: $0) }
            if !phrases.isEmpty {
                Button("Delete All Phrases", role: .destructive) { clearing = true }
            }
        }
        .navigationTitle("Personal Phrases")
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { transferError = true; return }
            importTask?.cancel()
            importTask = Task { [original = phrases] in
                do {
                    let updated = try await PhraseFile.merging(url, into: original)
                    guard !Task.isCancelled, original == phrases else { return }
                    phrases = updated
                } catch { transferError = true }
            }
        }
        .onChange(of: phrases) { importTask?.cancel() }
        .onDisappear { importTask?.cancel() }
        .fileExporter(isPresented: $exporting, document: PhraseFile(phrases),
                      contentType: .json, defaultFilename: "SI Phrases") { result in
            if case .failure = result { transferError = true }
        }
        .alert("Could not transfer phrases", isPresented: $transferError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check the file and destination. SI accepts up to 4 MB and 1,000 phrases.")
        }
        .navigationDestination(isPresented: $adding) { PhraseEditor(phrases: $phrases, entry: nil) }
        .confirmationDialog("Delete all personal phrases?", isPresented: $clearing, titleVisibility: .visible) {
            Button("Delete All", role: .destructive) { phrases.removeAll() }
        }
    }
}

private struct PhraseEditor: View {
    @Binding var phrases: [UserPhrase]
    let entry: UserPhrase?
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var text = ""
    @State private var language = InputLanguage.simplifiedChinese
    @State private var pinned = false
    @State private var invalid = false

    var body: some View {
        Form {
            TextField("Spelling", text: $input).textInputAutocapitalization(.never).autocorrectionDisabled()
            TextField("Phrase", text: $text, axis: .vertical)
            Picker("Phrase language", selection: $language) {
                ForEach(InputLanguage.allCases) { Text(LocalizedStringKey($0.displayName)).tag($0) }
            }
            Toggle("Pin for exact spelling", isOn: $pinned)
            if invalid { Text("Use a unique phrase and a spelling of up to 64 letters with optional apostrophes.").foregroundStyle(.red) }
        }
        .navigationTitle(entry == nil ? Text("New Phrase") : Text("Edit Phrase"))
        .onAppear {
            guard let entry else { return }
            input = entry.input
            text = entry.text
            language = entry.language
            pinned = entry.isPinned
        }
        .toolbar { Button("Save", action: save).disabled(input.isEmpty || text.isEmpty) }
    }

    private func save() {
        do {
            var dictionary = try UserDictionary(entries: phrases)
            try dictionary.upsert(UserPhrase(id: entry?.id ?? UUID(), input: input, text: text,
                                             language: language, isPinned: pinned))
            phrases = dictionary.entries
            dismiss()
        } catch { invalid = true }
    }
}
