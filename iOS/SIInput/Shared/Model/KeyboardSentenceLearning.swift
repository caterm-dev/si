import Foundation
import Observation
import SICore

/// The system keyboard owns this directory. It is outside the shared App Group.
private actor SentencePreferences {
    let directory: URL
    private var file: URL { directory.appending(path: "enabled.json") }

    init(directory: URL) { self.directory = directory }

    func load() throws -> Bool {
        var folder = directory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        do {
            return try JSONDecoder().decode(Bool.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return true
        }
    }

    func save(_ enabled: Bool) throws {
        try JSONEncoder().encode(enabled).write(to: file, options: [.atomic, .completeFileProtection])
    }
}

@MainActor
@Observable
final class KeyboardSentenceLearning {
    static let shared = KeyboardSentenceLearning()

    private let preferences: SentencePreferences
    private let store: SentenceLearningStore
    private(set) var enabled = false
    private(set) var busy = false
    private(set) var model: SentenceLearningModel?
    private(set) var summary: SentenceLearningSummary?
    private(set) var error: String?
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private var queued: [String] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var retryAction = Action.load

    private enum Action {
        case load, save(Bool), clear
    }

    init(directory: URL = .applicationSupportDirectory) {
        let folder = directory.appending(path: "SentenceLearning", directoryHint: .isDirectory)
        preferences = SentencePreferences(directory: folder)
        store = SentenceLearningStore(profile: folder.appending(path: "model.si-user"))
        update(.load)
    }

    func setEnabled(_ value: Bool) { update(.save(value)) }
    func clear() { update(.clear) }
    func retry() { update(retryAction) }

    // Immediately drop pending text and ranking evidence. Wait for any writer before deletion.
    private func update(_ action: Action) {
        guard !busy else { return }
        generation += 1
        let previous = worker
        queued.removeAll()
        model = nil
        summary = nil
        error = nil
        busy = true
        if case let .save(value) = action { enabled = value }
        worker = Task {
            await previous?.value
            do {
                if case .clear = action { try await store.clear() }
                if case let .save(value) = action { try await preferences.save(value) }
                enabled = try await preferences.load()
                let saved = try await store.loadModel()
                summary = saved?.summary ?? SentenceLearningSummary()
                model = enabled ? saved : nil
            } catch {
                retryAction = action
                switch action {
                case .clear: self.error = "Could not clear sentence data. Try again."
                case .save: self.error = "Could not save the sentence setting. Try again."
                case .load: self.error = "Could not load sentence data. Learning is paused."
                }
            }
            busy = false
            worker = nil
        }
    }

    var canRecord: Bool {
        enabled && !busy && error == nil && queued.count < SentenceLearningStore.maximumBatchSize
    }

    /// Keep the suffix of the available current line without splitting a grapheme.
    static func line(before text: String) -> String? {
        var start = text.endIndex
        var remaining = 2_048
        while start > text.startIndex, remaining > 0 {
            let previous = text.index(before: start)
            let character = text[previous]
            guard !character.isNewline, character.utf16.count <= remaining else { break }
            remaining -= character.utf16.count
            start = previous
        }
        let line = text[start...].trimmingCharacters(in: .whitespaces)
        return line.isEmpty ? nil : line
    }

    /// A proxy read can synchronously change the active document or selection.
    func recordReturn(eligible: () -> Bool, precedingText: () -> String?) {
        guard canRecord, eligible(), let text = precedingText(), eligible(), canRecord,
              let line = Self.line(before: text) else { return }
        queued.append(line)
        guard worker == nil else { return }
        let current = generation
        worker = Task {
            while generation == current, !queued.isEmpty {
                var bytes = 0
                let end = queued.firstIndex { line in
                    bytes += line.utf8.count
                    return bytes > SentenceLearningStore.maximumBatchBytes
                } ?? queued.endIndex
                let batch = Array(queued[..<end])
                queued.removeFirst(end)
                do {
                    let updated = try await store.ingestModel(batch, batchID: UUID())
                    guard generation == current else { return }
                    model = updated
                    summary = updated?.summary ?? SentenceLearningSummary()
                } catch {
                    guard generation == current else { return }
                    // Drop uncommitted text. Retry reloads the last atomic snapshot.
                    queued.removeAll()
                    retryAction = .load
                    summary = nil
                    self.error = "Could not save sentence data. Learning is paused."
                    break
                }
            }
            if generation == current { worker = nil }
        }
    }

    func waitForPendingWork() async { await worker?.value }
}
