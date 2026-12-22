import SwiftUI
import SICore
import UniformTypeIdentifiers

struct PhraseFile: FileDocument {
    static let readableContentTypes: [UTType] = [.json]
    private let phrases: [UserPhrase]

    init(_ phrases: [UserPhrase]) {
        self.phrases = phrases
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        phrases = try UserDictionaryArchive.decode(data).entries
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let data = try UserDictionaryArchive.encode(UserDictionary(entries: phrases))
        return FileWrapper(regularFileWithContents: data)
    }

    @concurrent
    static func merging(_ url: URL, into entries: [UserPhrase]) async throws -> [UserPhrase] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: UserDictionaryArchive.maximumBytes + 1) ?? Data()
        var dictionary = try UserDictionary(entries: entries)
        try dictionary.merge(UserDictionaryArchive.decode(data))
        return dictionary.entries
    }
}
