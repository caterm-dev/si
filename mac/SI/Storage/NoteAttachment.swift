import Foundation
import Darwin

enum NoteDrop: Sendable {
    case files([URL])
    case bytes(String, Data)
}

// Decode-only support for existing attachments, including folders.
struct NoteAttachment: Decodable, Sendable {
    enum Problem: Error { case unsupported, capacity }

    private struct Entry: Codable {
        let path: [String]
        let data: Data?
    }
    private let entries: [Entry]

    func export(to folder: URL) throws {
        let manager = FileManager.default
        let root = folder.appendingPathComponent("SI-" + UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        do {
            for entry in entries {
                try Task.checkCancellation()
                var url = root
                for component in entry.path {
                    guard !component.isEmpty, component != ".", component != "..",
                          !component.contains("/"), !component.contains("\0") else { throw Problem.unsupported }
                    url.appendPathComponent(component)
                }
                if let data = entry.data {
                    try data.write(to: url, options: .withoutOverwriting)
                } else {
                    try manager.createDirectory(at: url, withIntermediateDirectories: false)
                }
            }
        } catch {
            try? manager.removeItem(at: root)
            throw error
        }
    }
}
