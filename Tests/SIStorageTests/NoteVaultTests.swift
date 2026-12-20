import CryptoKit
import Foundation
import Testing
@testable import SIStorage

struct NoteVaultTests {
    private let password = "Synthetic 示例 123"
    private let manager = FileManager.default

    private func store(_ root: URL) -> NoteStore {
        NoteStore(testArchive: root.appending(path: "notes-v1.enc"), key: SymmetricKey(size: .bits256))
    }

    @Test func generatedPasswordsSkipUnconfiguredAndLegacyArchives() async throws {
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let store = store(root)
        try await store.appendGeneratedPassword("Synthetic1", applicationName: "Example Editor")
        #expect(try manager.contentsOfDirectory(atPath: root.path).isEmpty)

        try await store.append(text: "Existing local note", drop: nil)
        let index = root.appending(path: "notes-v1.enc")
        let original = try Data(contentsOf: index)
        try await store.appendGeneratedPassword("Synthetic2", applicationName: "Example Editor")
        #expect(try Data(contentsOf: index) == original)
        try await store.relocateVault(to: root.appending(path: "New.sivault"), newPassword: password)
        #expect(try await store.load().map(\.text) == ["Existing local note"])
    }

    @Test func generatedPasswordsUseTheSelectedEncryptedStoreAndKeepExactBytes() async throws {
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let store = store(root)
        let vault = root.appending(path: "Passwords.sivault")
        try await store.relocateVault(to: vault, newPassword: password)
        let first = "Synthetic-Only!@#$%^&*_-+="
        try await store.appendGeneratedPassword(first, applicationName: "Example Editor")
        let encrypted = try Data(contentsOf: vault.appending(path: "notes-v1.enc"))
        #expect(encrypted.range(of: Data(first.utf8)) == nil)
        #expect(encrypted.range(of: Data("Example Editor".utf8)) == nil)
        try await store.appendGeneratedPassword("Synthetic2", applicationName: "Example Editor")
        try await store.appendGeneratedPassword("Synthetic3", applicationName: nil)
        let notes = try await store.load()
        #expect(notes.map(\.listTitle) == ["Unknown application saved password",
                                         "Example Editor application saved password",
                                         "Example Editor application saved password"])
        #expect(notes.map(\.text) == ["Synthetic3", "Synthetic2", first])
        #expect(notes.allSatisfy { $0.attachmentBytes == nil && $0.files == nil })
        let saved = try #require(notes.first)
        let remaining = try await store.update(saved, delete: true)
        #expect(remaining.count == 2)

        try manager.moveItem(at: vault, to: root.appending(path: "Offline.sivault"))
        await #expect(throws: Error.self) {
            try await store.appendGeneratedPassword("Synthetic4", applicationName: "Example Editor")
        }
        #expect(!manager.fileExists(atPath: root.appending(path: "notes-v1.enc").path))
    }

    @Test func migrateMoveReopenAndChangePassword() async throws {
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        let second = root.appending(path: "second")
        try manager.createDirectory(at: second, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let first = store(root)
        let original = root.appending(path: "notes-v1.enc")
        let vault = root.appending(path: "Example.sivault")
        let copy = second.appending(path: "Moved.sivault")
        let content = Data(repeating: 42, count: 1_048_577)
        try await first.append(text: "Synthetic body", title: "Synthetic title", drop: .bytes("file", content))
        let note = try #require(try await first.load().first)
        let name = note.id.uuidString + ".attachment"
        let other = root.appending(path: "Unrelated")
        try Data([1]).write(to: other)
        try await first.relocateVault(to: vault, newPassword: password)
        #expect(!manager.fileExists(atPath: original.path))
        #expect(!manager.fileExists(atPath: root.appending(path: name).path))
        #expect(try Data(contentsOf: other) == Data([1]))
        let metadata = try Data(contentsOf: vault.appending(path: "vault.json"))
        #expect(metadata.range(of: Data(password.utf8)) == nil)
        #expect(metadata.range(of: Data("Synthetic".utf8)) == nil)
        try await first.relocateVault(to: copy)
        #expect(!manager.fileExists(atPath: vault.path))
        #expect(try await first.load().first?.title == "Synthetic title")
        try await first.append(text: "Second", drop: nil)
        let fresh = store(second)
        try await fresh.append(text: "Separate local note", drop: nil)
        await #expect(throws: NoteStore.Failure.invalidPassword) {
            try await fresh.openVault(copy, password: "Wrong password")
        }
        #expect(try await fresh.currentVault() == nil)
        try await fresh.openVault(copy, password: password)
        #expect(try await fresh.load().map(\.text) == ["Second", "Synthetic body"])
        try await fresh.export(note.id, to: second)
        let export = try #require(try manager.contentsOfDirectory(at: second, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent.hasPrefix("SI-") })
        #expect(try Data(contentsOf: export.appending(path: "file")) == content)
        let before = try Data(contentsOf: copy.appending(path: name))
        await #expect(throws: NoteStore.Failure.invalidPassword) {
            try await fresh.changePassword(current: "Wrong password", new: "Different synthetic")
        }
        try await fresh.changePassword(current: password, new: "Different synthetic")
        #expect(try Data(contentsOf: copy.appending(path: name)) == before)
        await #expect(throws: NoteStore.Failure.invalidPassword) { try await fresh.unlockVault(password: password) }
        try await fresh.unlockVault(password: "Different synthetic")
        for item in try await fresh.load() { _ = try await fresh.update(item, delete: true) }
        #expect(try await fresh.load().isEmpty)
        try await fresh.unlockVault(password: "Different synthetic")
        try await fresh.useLocalArchive()
        #expect(try await fresh.load().map(\.text) == ["Separate local note"])
        #expect(manager.fileExists(atPath: copy.path))
    }

    @Test func damagedRecoveryMetadataBlocksMovesAndWrites() async throws {
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let store = store(root)
        let vault = root.appending(path: "Test.sivault")
        let target = root.appending(path: "Target.sivault")
        try await store.relocateVault(to: vault, newPassword: password)
        try await store.append(text: "Original", drop: nil)
        let file = vault.appending(path: "vault.json")
        let valid = try Data(contentsOf: file)
        var header = try #require(try JSONSerialization.jsonObject(with: valid) as? [String: Any])
        header["salt"] = Data(repeating: 0, count: 16).base64EncodedString()
        try JSONSerialization.data(withJSONObject: header).write(to: file)
        await #expect(throws: Error.self) { try await store.append(text: "New", drop: nil) }
        await #expect(throws: Error.self) { try await store.relocateVault(to: target) }
        #expect(!manager.fileExists(atPath: target.path))
        try valid.write(to: file)
        #expect(try await store.load().map(\.text) == ["Original"])
    }

    @Test func failedMoveAndMissingPackageNeverReplaceTheSource() async throws {
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let store = store(root)
        let source = root.appending(path: "New.sivault")
        let target = root.appending(path: "Occupied.sivault")
        try Data([42]).write(to: target)
        await #expect(throws: NoteStore.Failure.shortPassword) {
            try await store.relocateVault(to: source, newPassword: "short")
        }
        try await store.relocateVault(to: source, newPassword: password)
        try await store.append(text: "Example", drop: nil)
        await #expect(throws: NoteStore.Failure.destinationExists) { try await store.relocateVault(to: target) }
        #expect(try Data(contentsOf: target) == Data([42]))
        #expect(try await store.load().first?.text == "Example")
        let offline = root.appending(path: "Offline.sivault")
        try manager.moveItem(at: source, to: offline)
        await #expect(throws: Error.self) { try await store.append(text: "Unavailable", drop: nil) }
        #expect(!manager.fileExists(atPath: source.path))
        try await store.openVault(offline, password: password)
        #expect(try await store.load().first?.text == "Example")
    }
}
