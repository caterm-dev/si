import CryptoKit
import Foundation
import Testing
@testable import SIStorage

struct NoteStoreTests {
    @Test func encryptedRoundTripAndDeletion() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let key = SymmetricKey(size: .bits256)
        let store = NoteStore(testArchive: url, key: key)
        let note = SecureNote(id: UUID(), date: Date(), text: "Synthetic e\u{301}\n测试")
        _ = try await store.update(note, delete: false)
        let data = try Data(contentsOf: url)
        #expect(data.range(of: Data("Synthetic".utf8)) == nil)
        let reopened = NoteStore(testArchive: url, key: key)
        let saved = try await reopened.load()
        #expect(saved.first?.text.utf8.elementsEqual(note.text.utf8) == true)
        var damaged = data
        damaged[0] ^= 1
        try damaged.write(to: url)
        await #expect(throws: Error.self) { try await reopened.update(note, delete: false) }
        #expect(try Data(contentsOf: url) == damaged)
        try data.write(to: url)
        _ = try await reopened.update(note, delete: true)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }
}

extension NoteStoreTests {
    @Test(arguments: ["Text.rtf", "Image.png", "Document.pdf"])
    func inlineDataSurvivesReopen(name: String) async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let url = root.appending(path: "index")
        let key = SymmetricKey(size: .bits256)
        let store = NoteStore(testArchive: url, key: key)
        let text = SecureNote(id: UUID(), date: Date(), text: "Existing")
        _ = try await store.update(text, delete: false)
        let note = SecureNote(id: UUID(), date: Date(), text: name)
        let data = Data([0, 255, 128, 42])
        _ = try await store.update(note, delete: false, drop: .bytes(name, data))
        let reopened = NoteStore(testArchive: url, key: key)
        let notes = try await reopened.load()
        #expect(notes.map(\.id) == [note.id, text.id])
        try await reopened.export(note.id, to: root)
        let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let output = try #require(children.first { $0.lastPathComponent.hasPrefix("SI-") })
        #expect(try Data(contentsOf: output.appending(path: name)) == data)
        let remaining = try await reopened.update(note, delete: true)
        #expect(remaining.map(\.id) == [text.id])
    }

    @Test func attachmentRoundTripAndFolderRejection() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.resolvingSymlinksInPath().appending(path: UUID().uuidString)
        defer { try? manager.removeItem(at: root) }
        let folder = root.appending(path: "Synthetic")
        try manager.createDirectory(at: folder.appending(path: "empty"), withIntermediateDirectories: true)
        let file = folder.appending(path: "图.png")
        let content = Data(repeating: 42, count: 1_048_577)
        try content.write(to: file)
        let store = NoteStore(testArchive: root.appending(path: "index"), key: SymmetricKey(size: .bits256))
        let note = SecureNote(id: UUID(), date: Date(), text: "Synthetic")
        let link = folder.appending(path: "link")
        try manager.createSymbolicLink(at: link, withDestinationURL: file)
        await #expect(throws: NoteAttachment.Problem.self) {
            try await store.update(note, delete: false, drop: .files([file, folder]))
        }
        #expect(throws: NoteAttachment.Problem.self) {
            try NoteStream(key: SymmetricKey(size: .bits256), id: note.id, progress: Progress(totalUnitCount: -1))
                .save(.files([link]), to: root.appending(path: "bad"))
        }
        try manager.removeItem(at: link)
        let large = folder.appending(path: "large")
        try Data().write(to: large)
        let handle = try FileHandle(forWritingTo: large)
        try handle.truncate(atOffset: 51 * 1024 * 1024)
        try handle.close()
        let progress = Progress(totalUnitCount: -1)
        _ = try await store.update(note, delete: false, drop: .files([file, large]), progress: progress)
        #expect(progress.completedUnitCount == 51 * 1024 * 1024 + content.count)
        let encrypted = root.appending(path: note.id.uuidString + ".attachment")
        #expect(try Data(contentsOf: encrypted).range(of: content.prefix(128)) == nil)
        try await store.export(note.id, to: root)
        let children = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        let output = try #require(children.first { $0.lastPathComponent.hasPrefix("SI-") })
        #expect(try Data(contentsOf: output.appending(path: "图.png")) == content)
        #expect(manager.fileExists(atPath: output.appending(path: "large").path))
        let handleForDamage = try FileHandle(forWritingTo: encrypted)
        try handleForDamage.seek(toOffset: 1_048_600)
        let original = try FileHandle(forReadingFrom: encrypted)
        try original.seek(toOffset: 1_048_600)
        let byte = try #require(try original.read(upToCount: 1)?.first)
        try original.close()
        try handleForDamage.write(contentsOf: Data([byte ^ 1]))
        try handleForDamage.close()
        await #expect(throws: Error.self) { try await store.export(note.id, to: root) }
        let after = try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        #expect(Set(after) == Set(children))
        _ = try await store.update(note, delete: true)
        #expect(!manager.fileExists(atPath: encrypted.path))
        #expect(try Data(contentsOf: file) == content)
    }

    @Test func cancellationSpaceAndRecovery() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }
        let index = root.appending(path: "index")
        let key = SymmetricKey(size: .bits256)
        let store = NoteStore(testArchive: index, key: key)
        let note = SecureNote(id: UUID(), date: Date(), text: "Example")
        let progress = Progress(totalUnitCount: -1)
        progress.cancel()
        await #expect(throws: CancellationError.self) {
            try await store.update(note, delete: false, drop: .bytes("a", Data([1])), progress: progress)
        }
        let attachment = root.appending(path: note.id.uuidString + ".attachment")
        #expect(!manager.fileExists(atPath: attachment.path))
        try Data([42]).write(to: attachment)
        let recovered = try await store.load()
        #expect(recovered.isEmpty)
        #expect(!manager.fileExists(atPath: attachment.path))
        let stream = NoteStream(key: key, id: note.id, progress: Progress(totalUnitCount: -1))
        #expect(throws: NoteAttachment.Problem.self) {
            try stream.export([NoteFile(name: "big", size: Int.max / 2)], from: attachment, to: root)
        }
    }
}
