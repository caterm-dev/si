import Foundation
import SICore

/// Private to the keyboard extension. The containing app cannot read this archive.
actor KeyboardLearningStore {
    struct Archive: Codable {
        var enabled: Bool
        var entries: [ApplicationVocabularyEntry]
    }

    private let file: URL
    private var revision = 0

    init(directory: URL = .applicationSupportDirectory) {
        file = directory.appendingPathComponent("vocabulary-v1.json")
    }

    func read() throws -> Archive {
        do {
            return try JSONDecoder().decode(Archive.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return Archive(enabled: false, entries: [])
        }
    }

    func save(_ memory: ApplicationMemory, enabled: Bool, revision: Int) throws {
        guard revision > self.revision else { return }
        self.revision = revision
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(Archive(enabled: enabled, entries: memory.vocabulary))
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }
}
