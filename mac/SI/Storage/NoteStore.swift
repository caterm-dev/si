import Foundation
import CryptoKit
import Security

struct SecureNote: Codable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let text: String
    var attachmentBytes: Int?
    var files: [NoteFile]?
}

actor NoteStore {
    static let shared = NoteStore()
    private var fixture: (URL, SymmetricKey)?

    private init() {}

    #if SWIFT_PACKAGE
    init(testArchive: URL, key: SymmetricKey) { fixture = (testArchive, key) }
    #endif
    enum Failure: Error { case unavailable }

    private func key(create: Bool) throws -> SymmetricKey {
        if let fixture { return fixture.1 }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.caterm.si.secure-notes",
            kSecAttrAccount as String: "v1",
            kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 {
            return SymmetricKey(data: bytes)
        }
        guard create, status == errSecItemNotFound else { throw Failure.unavailable }
        let key = SymmetricKey(size: .bits256)
        query.removeValue(forKey: kSecReturnData as String)
        query[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(query as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
        return key
    }

    private func location() throws -> URL {
        if let fixture { return fixture.0 }
        let manager = FileManager.default
        let folder = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            .appending(path: "SI/SecureNotes")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
        return folder.appending(path: "notes-v1.enc")
    }

    // Only the actor writes this archive. A marker identifies the single in-flight
    // sidecar across a crash. Never clean up if the index failed authentication.
    func load() throws -> [SecureNote] {
        let notes = try readIndex()
        let marker = try location().appendingPathExtension("pending")
        if FileManager.default.fileExists(atPath: marker.path) {
            let value = try String(contentsOf: marker, encoding: .utf8)
            guard let id = UUID(uuidString: value) else { throw Failure.unavailable }
            if !notes.contains(where: { $0.id == id }) {
                let file = try attachmentURL(id)
                if FileManager.default.fileExists(atPath: file.path) {
                    try FileManager.default.removeItem(at: file)
                }
            }
            try FileManager.default.removeItem(at: marker)
        }
        return notes
    }

    private func readIndex() throws -> [SecureNote] {
        let url = try location()
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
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
        if notes.isEmpty {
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
            try FileManager.default.removeItem(at: attachment)
        }
        if changesAttachment { try? FileManager.default.removeItem(at: marker) }
        return notes
    }
}
