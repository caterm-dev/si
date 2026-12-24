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
