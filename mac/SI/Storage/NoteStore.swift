import Foundation
import CryptoKit

struct SecureNote: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let text: String
    var title: String?
    var attachmentBytes: Int?
    var files: [NoteFile]?

    var listTitle: String {
        if let title { return title }
        return String(text.prefix(120).drop(while: { $0.isNewline }).prefix { !$0.isNewline })
    }
}

actor NoteStore {
    static let shared = NoteStore()
    private var fixture: (URL, SymmetricKey)?

    private init() {}

    #if SWIFT_PACKAGE
    init(testArchive: URL, key: SymmetricKey) { fixture = (testArchive, key) }
    #endif
    enum Failure: Error, Equatable {
        case unavailable, invalidPassword, shortPassword, destinationExists, originalRemains, setupRequired
    }

    private var fixtureKeys: [UUID: SymmetricKey] = [:]

    func key(create: Bool) throws -> SymmetricKey {
        if let vault = try currentVault() {
            let header = try NoteVaultHeader.read(vault.folder)
            guard vault.id == header.id, let key = try cachedKey(for: vault.id) else { throw Failure.unavailable }
            try header.verify(using: key)
            return key
        }
        if let fixture { return fixture.1 }
        if let key = try NoteKeychain.read("v1") { return key }
        guard create else { throw Failure.unavailable }
        let key = SymmetricKey(size: .bits256)
        try NoteKeychain.remember(key, account: "v1")
        return key
    }

    func hasLocalArchive() throws -> Bool {
        FileManager.default.fileExists(atPath: try legacyIndex().path)
    }

    func localArchiveKey() throws -> SymmetricKey {
        if let fixture { return fixture.1 }
        guard let key = try NoteKeychain.read("v1") else { throw Failure.unavailable }
        return key
    }

    private func cachedKey(for id: UUID) throws -> SymmetricKey? {
        if fixture != nil { return fixtureKeys[id] }
        return try NoteKeychain.read(id.uuidString)
    }

    func remember(_ key: SymmetricKey, id: UUID) throws {
        if fixture != nil {
            if let existing = fixtureKeys[id], existing != key { throw Failure.unavailable }
            fixtureKeys[id] = key
        } else {
            try NoteKeychain.remember(key, account: id.uuidString)
        }
    }

    func legacyIndex() throws -> URL {
        if let fixture { return fixture.0 }
        let manager = FileManager.default
        let folder = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            .appending(path: "SI/SecureNotes")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        return folder.appending(path: "notes-v1.enc")
    }

    private func location() throws -> URL {
        guard let vault = try currentVault() else { return try legacyIndex() }
        guard try NoteVaultHeader.read(vault.folder).id == vault.id else { throw Failure.unavailable }
        return vault.folder.appending(path: "notes-v1.enc")
    }

    // Only the actor writes this archive. A marker identifies the single in-flight
    // sidecar across a crash. Never clean up if the index failed authentication.
    func load() throws -> [SecureNote] {
        let notes = try readIndex()
        let marker = try location().appendingPathExtension("pending")
        if FileManager.default.fileExists(atPath: marker.path) {
            _ = try NoteVaultLocation.regularFile(marker, limit: 64)
            let value = try String(contentsOf: marker, encoding: .utf8)
            guard let id = UUID(uuidString: value) else { throw Failure.unavailable }
            if !notes.contains(where: { $0.id == id }) {
                let file = try attachmentURL(id)
                if FileManager.default.fileExists(atPath: file.path) {
                    _ = try NoteVaultLocation.regularFile(file)
                    try FileManager.default.removeItem(at: file)
                }
            }
            try FileManager.default.removeItem(at: marker)
        }
        return notes
    }

    private func readIndex() throws -> [SecureNote] {
        let url = try location()
        if try currentVault() != nil {
            _ = try NoteVaultLocation.regularFile(url, limit: 8_388_608 + 28)
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            guard try currentVault() == nil else { throw Failure.unavailable }
            return []
        }
        let clear = try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: key(create: false))
        return try JSONDecoder().decode([SecureNote].self, from: clear)
    }

    private func attachmentURL(_ id: UUID) throws -> URL {
        try location().deletingLastPathComponent().appendingPathComponent(id.uuidString + ".attachment")
    }

    func export(_ id: UUID, to folder: URL, progress: Progress = Progress(totalUnitCount: -1)) throws {
        guard let note = try load().first(where: { $0.id == id && $0.attachmentBytes != nil }) else {
            throw Failure.unavailable
        }
        if let files = note.files {
            let stream = try NoteStream(key: key(create: false), id: id, progress: progress)
            return try stream.export(files, from: attachmentURL(id), to: folder)
        }
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: attachmentURL(id)))
        let data = try AES.GCM.open(box, using: key(create: false), authenticating: Data(id.uuidString.utf8))
        try PropertyListDecoder().decode(NoteAttachment.self, from: data).export(to: folder)
    }

    /// Only a selected master-password vault may receive generated passwords.
    func appendGeneratedPassword(_ password: String, applicationName: String?) throws {
        guard try currentVault() != nil else { return }
        let name = applicationName?.split(whereSeparator: \.isWhitespace).joined(separator: " ") ?? ""
        let title = "\(name.isEmpty ? "Unknown" : name) application saved password"
        try append(text: password, title: title, drop: nil)
    }

    // Keep the decrypted index inside the actor when adding from the public composer.
    func append(text: String, title: String = "", drop: NoteDrop?,
                progress: Progress = Progress(totalUnitCount: -1)) throws {
        guard drop != nil || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw Failure.unavailable
        }
        if fixture == nil, try currentVault() == nil,
           !FileManager.default.fileExists(atPath: try legacyIndex().path) { throw Failure.setupRequired }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = SecureNote(id: UUID(), date: .now, text: text, title: trimmedTitle.isEmpty ? nil : trimmedTitle)
        _ = try update(note, delete: false, drop: drop, progress: progress)
    }

    func update(_ note: SecureNote, delete: Bool, drop: NoteDrop? = nil,
                progress: Progress = Progress(totalUnitCount: -1)) throws -> [SecureNote] {
        var note = note
        var notes = try load()
        let existing = notes.first { $0.id == note.id }
        guard delete ? existing != nil : existing == nil else { throw Failure.unavailable }
        let attachment = try attachmentURL(note.id)
        let marker = try location().appendingPathExtension("pending")
        let changesAttachment = drop != nil || existing?.attachmentBytes != nil
        if changesAttachment {
            try Data(note.id.uuidString.utf8).write(to: marker, options: .atomic)
        }
        var rollback = false
        defer { if rollback { try? FileManager.default.removeItem(at: attachment) } }
        if let drop, !delete {
            let stream = try NoteStream(key: key(create: true), id: note.id, progress: progress)
            let (files, bytes) = try stream.save(drop, to: attachment)
            rollback = true
            note.files = files
            note.attachmentBytes = bytes
            try Task.checkCancellation()
        }
        notes.removeAll { $0.id == note.id }
        if !delete { notes.insert(note, at: 0) }
        let url = try location()
        if notes.isEmpty, try currentVault() == nil {
            try FileManager.default.removeItem(at: url)
        } else {
            let data = try JSONEncoder().encode(notes)
            guard data.count <= 8_388_608,
                  let sealed = try AES.GCM.seal(data, using: key(create: !delete)).combined
            else { throw Failure.unavailable }
            try sealed.write(to: url, options: .atomic)
        }
        rollback = false
        if delete, existing?.attachmentBytes != nil {
            _ = try NoteVaultLocation.regularFile(attachment)
            try FileManager.default.removeItem(at: attachment)
        }
        if changesAttachment { try? FileManager.default.removeItem(at: marker) }
        return notes
    }
}
