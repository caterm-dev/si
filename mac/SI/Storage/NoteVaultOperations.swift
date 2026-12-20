import CryptoKit
import Darwin
import Foundation

extension NoteStore {
    private func pointer() throws -> URL {
        try legacyIndex().appendingPathExtension("location")
    }

    func currentVault() throws -> NoteVaultLocation? {
        let url = try pointer()
        do {
            let location = try JSONDecoder().decode(NoteVaultLocation.self, from: Data(contentsOf: url))
            guard location.folder.isFileURL else { throw Failure.unavailable }
            return location
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    private func select(_ vault: NoteVaultLocation, key: SymmetricKey) throws {
        try remember(key, id: vault.id)
        try JSONEncoder().encode(vault).write(to: pointer(), options: .atomic)
    }

    func vaultFolder() throws -> URL {
        if let vault = try currentVault() { return vault.folder }
        return try legacyIndex().deletingLastPathComponent().appending(path: NoteVaultLocation.filename)
    }

    func useLocalArchive() throws {
        let folder = try legacyIndex().deletingLastPathComponent()
        _ = try validatedIndex(folder, key: localArchiveKey())
        try Task.checkCancellation()
        guard unlink(try pointer().path) == 0 else { throw Failure.unavailable }
    }

    private func validatedIndex(_ folder: URL, key: SymmetricKey) throws -> [SecureNote] {
        let url = folder.appending(path: "notes-v1.enc")
        _ = try NoteVaultLocation.regularFile(url, limit: 8_388_608 + 28)
        let box = try AES.GCM.SealedBox(combined: Data(contentsOf: url))
        let notes = try JSONDecoder().decode([SecureNote].self, from: AES.GCM.open(box, using: key))
        guard Set(notes.map(\.id)).count == notes.count else { throw Failure.unavailable }
        for note in notes {
            if let size = note.attachmentBytes {
                let url = folder.appending(path: note.id.uuidString + ".attachment")
                guard try NoteVaultLocation.regularFile(url) == size else { throw Failure.unavailable }
            }
        }
        return notes
    }

    /// Authenticate an external package before changing either the local key or the active path.
    func openVault(_ folder: URL, password: String) throws {
        let header = try NoteVaultHeader.read(folder)
        let key = try header.unlock(password)
        _ = try validatedIndex(folder, key: key)
        try Task.checkCancellation()
        try select(NoteVaultLocation(folder: folder, id: header.id), key: key)
    }

    func unlockVault(password: String) throws {
        guard let vault = try currentVault() else { throw Failure.setupRequired }
        let header = try NoteVaultHeader.read(vault.folder)
        guard vault.id == header.id else { throw Failure.unavailable }
        let key = try header.unlock(password)
        _ = try validatedIndex(vault.folder, key: key)
        try Task.checkCancellation()
        try remember(key, id: vault.id)
    }

    func changePassword(current: String, new: String) throws {
        guard let vault = try currentVault() else { throw Failure.setupRequired }
        let header = try NoteVaultHeader.read(vault.folder)
        guard header.id == vault.id else { throw Failure.unavailable }
        let key = try header.unlock(current)
        _ = try validatedIndex(vault.folder, key: key)
        let replacement = try NoteVaultHeader(id: header.id, key: key, password: new)
        try Task.checkCancellation()
        try remember(key, id: header.id)
        try replacement.write(vault.folder)
    }

    /// Create or migrate a legacy archive. A move preserves the existing password and key.
    func relocateVault(to destination: URL, newPassword: String? = nil) throws {
        let manager = FileManager.default
        let previous = try currentVault()
        let parent = destination.deletingLastPathComponent()
        guard destination.isFileURL, destination.pathExtension.lowercased() == "sivault",
              !parent.pathComponents.contains(where: { $0.lowercased().hasSuffix(".sivault") })
        else { throw Failure.unavailable }
        guard !manager.fileExists(atPath: destination.path) else { throw Failure.destinationExists }
        let notes = try load()
        let source = try previous?.folder.appending(path: "notes-v1.enc") ?? legacyIndex()
        let hasIndex = manager.fileExists(atPath: source.path)
        let key = try hasIndex ? self.key(create: false) : SymmetricKey(size: .bits256)
        let header: NoteVaultHeader
        if let previous {
            guard hasIndex, newPassword == nil else { throw Failure.unavailable }
            header = try NoteVaultHeader.read(previous.folder)
            guard header.id == previous.id else { throw Failure.unavailable }
        } else {
            guard let newPassword else { throw Failure.setupRequired }
            header = try NoteVaultHeader(id: UUID(), key: key, password: newPassword)
        }
        let stage = parent.appending(path: ".si-" + UUID().uuidString + ".sivault")
        try manager.createDirectory(at: stage, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        var staged = true
        defer { if staged { try? manager.removeItem(at: stage) } }
        try header.write(stage)
        let target = stage.appending(path: "notes-v1.enc")
        var originals: [URL] = []
        if hasIndex {
            _ = try NoteVaultLocation.regularFile(source, limit: 8_388_608 + 28)
            try manager.copyItem(at: source, to: target)
            originals.append(source)
        } else {
            guard let empty = try AES.GCM.seal(Data("[]".utf8), using: key).combined else {
                throw Failure.unavailable
            }
            try empty.write(to: target)
        }
        for note in notes where note.attachmentBytes != nil {
            try Task.checkCancellation()
            let name = note.id.uuidString + ".attachment"
            let file = source.deletingLastPathComponent().appending(path: name)
            _ = try NoteVaultLocation.regularFile(file)
            let copy = stage.appending(path: name)
            try manager.copyItem(at: file, to: copy)
            guard manager.contentsEqual(atPath: file.path, andPath: copy.path) else { throw Failure.unavailable }
            originals.append(file)
        }
        let stagedHeader = try NoteVaultHeader.read(stage)
        try stagedHeader.verify(using: key)
        guard stagedHeader.id == header.id,
              try validatedIndex(stage, key: key).map(\.id) == notes.map(\.id)
        else { throw Failure.unavailable }
        if hasIndex, !manager.contentsEqual(atPath: source.path, andPath: target.path) {
            throw Failure.unavailable
        }
        if let previous {
            let current = try NoteVaultHeader.read(previous.folder)
            guard current.authentication == header.authentication else { throw Failure.unavailable }
            originals.append(previous.folder.appending(path: "vault.json"))
        }
        try Task.checkCancellation()
        try manager.moveItem(at: stage, to: destination)
        staged = false
        do {
            try select(NoteVaultLocation(folder: destination, id: header.id), key: key)
        } catch {
            try? manager.moveItem(at: destination, to: stage)
            staged = true
            throw error
        }

        // Only unlink files in the authenticated archive. Never recursively remove a user folder.
        for file in originals {
            guard unlink(file.path) == 0 else { throw Failure.originalRemains }
        }
        if let previous, rmdir(previous.folder.path) != 0 { throw Failure.originalRemains }
    }
}
