import Foundation
#if SWIFT_PACKAGE
import SICore
#endif

public actor AppLearningStore {
    public struct Profile: Sendable, Equatable {
        public let updated: Date
        public let words: Int
        public let grams: Int
    }

    public enum Failure: Error { case storage, staleSnapshot }
    private struct OpenSnapshot {
        let epoch: UInt64
        let reader: RustAppLearningData
    }
    private let root: URL
    private let identity = "shared"
    private var directory: URL { root.appending(path: identity, directoryHint: .isDirectory) }
    private var session: RustAppLearning?
    private var prepared = false
    private var snapshots: [UUID: OpenSnapshot] = [:]
    private var epoch: UInt64 = 0

    public init(root: URL) { self.root = root }

    public func generation() -> UInt64 { epoch }

    public func conversionModel(userModel: SentenceLearningModel?) throws -> SentenceLearningModel? {
        guard try prepare(), hasModel else { return nil }
        return try SentenceLearningModel.loadApp(at: directory, bundle: identity, userModel: userModel)
    }

    public func openData() throws -> UUID {
        guard try prepare(), hasModel else { throw Failure.storage }
        guard let reader = RustAppLearningData(directory: directory, bundle: identity) else { throw Failure.storage }
        let id = UUID()
        snapshots[id] = OpenSnapshot(epoch: epoch, reader: reader)
        return id
    }

    public func closeData(_ snapshot: UUID) { snapshots[snapshot] = nil }

    public func dataPage(_ snapshot: UUID, kind: AppLearningDataKind, search: String = "",
                         ascending: Bool = false, offset: Int = 0) throws -> AppLearningDataPage {
        guard let opened = snapshots[snapshot], opened.epoch == epoch else { throw Failure.staleSnapshot }
        return try opened.reader.page(kind: kind, search: search, ascending: ascending, offset: offset)
    }

    public func deleteData(_ snapshot: UUID, kind: AppLearningDataKind, id: Int) throws {
        guard let opened = snapshots[snapshot], opened.epoch == epoch else { throw Failure.staleSnapshot }
        // Reject snapshots captured/queued before this management action, including clear/recreate.
        epoch &+= 1
        snapshots.removeAll()
        do {
            try opened.reader.delete(kind: kind, id: id, session: session)
        } catch RustAppLearningData.Failure.stale {
            throw Failure.staleSnapshot
        } catch { throw Failure.storage }
    }

    public enum Observation: Sendable, Equatable {
        case unchanged
        case published(matchedWords: Int)
    }

    public func observe(bundle: String, paragraphs: [String], expectedGeneration: UInt64? = nil) throws -> Bool {
        try observeWithReport(bundle: bundle, paragraphs: paragraphs, expectedGeneration: expectedGeneration) != .unchanged
    }

    public func observeWithReport(bundle: String, paragraphs: [String], expectedGeneration: UInt64? = nil) throws -> Observation {
        guard expectedGeneration == nil || expectedGeneration == epoch else { throw Failure.storage }
        guard paragraphs.reduce(0, { $0 + $1.utf8.count }) <= RustAppLearning.maximumSnapshotBytes else { return .unchanged }
        guard !bundle.isEmpty, !bundle.utf8.contains(0) else { throw Failure.storage }
        if session == nil {
            if paragraphs.isEmpty { return .unchanged }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try prepare(), let writer = RustAppLearning(directory: directory, bundle: identity) else { throw Failure.storage }
            session = writer
        }
        guard let session, let changed = session.observe(source: bundle, paragraphs: paragraphs) else { throw Failure.storage }
        return changed ? .published(matchedWords: session.lastMatchedWords) : .unchanged
    }

    public func profile() throws -> Profile? {
        guard try prepare(), hasModel else { return nil }
        let url = directory.appending(path: "meta-v1.txt")
        let metadata = try String(contentsOf: url, encoding: .utf8).components(separatedBy: "\n")
        guard metadata.count >= 7, metadata[0] == "SI-APP-LEARNING-1", metadata[1] == identity,
              let timestamp = TimeInterval(metadata[2]), let words = Int(metadata[4]),
              let grams = Int(metadata[5]) else { throw Failure.storage }
        return Profile(updated: Date(timeIntervalSince1970: timestamp), words: words, grams: grams)
    }

    public func resetSessions() { epoch &+= 1; session = nil; snapshots.removeAll() }

    public func resetSessions(in applications: Set<String>) {
        for application in applications { session?.forget(source: application) }
    }

    public func clear() throws {
        resetSessions()
        prepared = false
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    private var hasModel: Bool {
        FileManager.default.fileExists(atPath: directory.appending(path: "meta-v1.txt").path)
    }

    private func prepare() throws -> Bool {
        guard FileManager.default.fileExists(atPath: root.path) else { return false }
        try validateRoot()
        if !prepared {
            // The former per-app directories used lowercase SHA-256 names.
            // Discard them without loading or combining their private contents.
            let files = FileManager.default
            for url in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                let name = url.lastPathComponent.utf8
                guard name.count == 64, name.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }),
                      try files.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory else { continue }
                try files.removeItem(at: url)
            }
            // Recover an interrupted first write even if metadata was not renamed yet.
            if files.fileExists(atPath: directory.appending(path: ".publishing").path) {
                guard RustAppLearningData(directory: directory, bundle: identity) != nil else { throw Failure.storage }
            }
            prepared = true
        }
        return true
    }

    private func validateRoot() throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: root.path)
        guard attributes[.type] as? FileAttributeType == .typeDirectory,
              let mode = attributes[.posixPermissions] as? NSNumber, mode.intValue & 0o077 == 0 else { throw Failure.storage }
    }
}
