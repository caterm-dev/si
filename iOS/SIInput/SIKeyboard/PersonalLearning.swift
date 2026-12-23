import SwiftUI
import SICore

@MainActor
@Observable
final class PersonalLearning {
    static let shared = PersonalLearning()
    private let store = KeyboardLearningStore()
    private var memory = ApplicationMemory()
    private var revision = 0
    private(set) var enabled = false
    private(set) var ready = false
    private(set) var error: String?
    private(set) var snapshot = ApplicationMemorySnapshot.empty

    var entries: [ApplicationVocabularyEntry] { memory.vocabulary }

    private init() {
        Task {
            do {
                let archive = try await store.read()
                memory = ApplicationMemory(vocabulary: archive.entries)
                enabled = archive.enabled
                snapshot = memory.snapshot(vocabularyEnabled: enabled)
                ready = true
            } catch {
                self.error = "Could not load learned words. Learning is paused."
            }
        }
    }

    func toggle() {
        enabled.toggle()
        save()
    }

    func record(_ commit: InputCommit) {
        if enabled && ready && memory.recordVocabulary(commit) { save() }
    }

    func delete(_ id: String) {
        memory.removeVocabulary(id: id)
        save()
    }

    func clear() {
        memory.clearVocabulary()
        save()
    }

    func save() {
        revision += 1
        snapshot = memory.snapshot(vocabularyEnabled: enabled)
        Task { [memory, enabled, revision] in
            do {
                try await store.save(memory, enabled: enabled, revision: revision)
                if revision == self.revision { error = nil }
            } catch {
                if revision == self.revision { self.error = "Changes could not be saved." }
            }
        }
    }
}

struct LearningPanel: View {
    let language: KeyboardLanguage
    let learning: PersonalLearning
    let sentences: KeyboardSentenceLearning
    let close: () -> Void
    @State private var confirming = false
    @State private var confirmingSentences = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Learning").font(.headline)
                Spacer()
                Button("Done", action: close)
            }
            .padding(.horizontal)
            .frame(minHeight: 44)
            List {
                Section {
                    Toggle("Sentence Learning", isOn: Binding(get: { sentences.enabled }, set: sentences.setEnabled))
                        .disabled(sentences.busy)
                    Text("On Return, SI learns from the available line before the cursor, including pasted text. Only words and counts stay on this device. Turning this off keeps the data and stops using it.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let error = sentences.error {
                        Text(LocalizedStringKey(error)).foregroundStyle(.red)
                        Button("Retry") { sentences.retry() }
                    }
                    if confirmingSentences {
                        Button("Confirm Clear Sentence Data", role: .destructive) {
                            sentences.clear()
                            confirmingSentences = false
                        }
                        .disabled(sentences.busy)
                        Button("Cancel") { confirmingSentences = false }
                    } else {
                        Button("Clear Sentence Data", role: .destructive) {
                            confirming = false
                            confirmingSentences = true
                        }
                        .disabled(sentences.busy)
                    }
                }
                Section("Personal Learning") {
                    if let error = learning.error {
                        Text(LocalizedStringKey(error)).foregroundStyle(.red)
                        if learning.ready { Button("Retry") { learning.save() } }
                    }
                    if learning.ready {
                        Toggle("Learn confirmed words", isOn: Binding(get: { learning.enabled }, set: { value in
                            if value != learning.enabled { learning.toggle() }
                        }))
                        Text("Stores up to 5,000 word choices on this device. Turning this off keeps saved words but stops using and learning them.")
                            .font(.footnote).foregroundStyle(.secondary)
                        if !learning.entries.isEmpty {
                            if confirming {
                                Button("Confirm Delete All", role: .destructive) { learning.clear(); confirming = false }
                                Button("Cancel") { confirming = false }
                            } else {
                                Button("Delete All Learned Words", role: .destructive) {
                                    confirmingSentences = false
                                    confirming = true
                                }
                            }
                            ForEach(learning.entries) { entry in
                                HStack {
                                    Text(entry.preference.text)
                                    Text(entry.preference.input).font(.caption).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Delete", systemImage: "trash", role: .destructive) { learning.delete(entry.id) }
                                        .labelStyle(.iconOnly)
                                }
                            }
                        }
                    }
                }
            }
            .listStyle(.plain)
        }
        .background(.background)
        .environment(\.locale, language.locale)
    }
}
