import Foundation

/// Explicit deletion of the retired raw archive without opening or decoding it.
public actor RetiredSentenceHistoryStore {
    public static let databasePath = "SI/SentenceHistory/sentences-v1.sqlite3"
    private let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func hasDatabaseFiles() -> Bool {
        databaseFiles.contains { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func clear() throws {
        for file in databaseFiles {
            try PrivateArchiveFile.erase(file)
        }
    }

    private var databaseFiles: [URL] {
        ["", "-journal", "-wal", "-shm"].map { URL(filePath: url.path + $0) }
    }
}
