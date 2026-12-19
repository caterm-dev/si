import CryptoKit
import Darwin
import Foundation

struct NoteFile: Codable, Sendable {
    let name: String
    let size: Int
}

struct NoteStream {
    private static let chunk = 1 << 20
    private let key: SymmetricKey
    private let id: UUID
    private let progress: Progress

    init(key: SymmetricKey, id: UUID, progress: Progress) {
        self.key = key
        self.id = id
        self.progress = progress
    }

    private func source(_ url: URL) throws -> (FileHandle, Int) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw NoteAttachment.Problem.unsupported }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size >= 0
        else { throw NoteAttachment.Problem.unsupported }
        return (file, Int(info.st_size))
    }

    private func destination(_ url: URL) throws -> FileHandle {
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw NoteStore.Failure.unavailable }
        return FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    }

    private func prepare(_ files: [NoteFile], at folder: URL, encrypt: Bool) throws -> Int {
        guard !files.isEmpty, Set(files.map { $0.name.lowercased() }).count == files.count
        else { throw NoteAttachment.Problem.unsupported }
        var total = 0
        var overhead = 0
        for file in files {
            guard file.size >= 0, !["", ".", ".."].contains(file.name),
                  !file.name.contains("/"), !file.name.contains("\0")
            else { throw NoteAttachment.Problem.unsupported }
            let chunks = max(1, file.size / Self.chunk + (file.size % Self.chunk == 0 ? 0 : 1))
            // Each combined GCM box adds a 12-byte nonce and a 16-byte tag.
            guard file.size <= Int.max - total - overhead - chunks * 28 else {
                throw NoteAttachment.Problem.capacity
            }
            total += file.size
            overhead += chunks * 28
        }
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: folder.path)
        if let free = attributes[.systemFreeSize] as? NSNumber,
           free.int64Value < total + (encrypt ? overhead : 0) { throw NoteAttachment.Problem.capacity }
        progress.totalUnitCount = Int64(max(1, total))
        return total + overhead
    }

    private func transfer(_ file: NoteFile, index: Int, input: FileHandle?, inline: Data?,
                          output: FileHandle, encrypt: Bool) throws {
        var offset = 0
        repeat {
            try Task.checkCancellation()
            if progress.isCancelled { throw CancellationError() }
            let count = min(Self.chunk, file.size - offset)
            let aad = Data("SI2/\(id)/\(index)/\(file.size)/\(offset)".utf8)
            let length = count + (encrypt ? 0 : 28)
            var data = Data()
            if let inline {
                data = inline.subdata(in: offset..<(offset + count))
            } else if let input {
                while data.count < length {
                    guard let part = try input.read(upToCount: length - data.count), !part.isEmpty
                    else { throw NoteStore.Failure.unavailable }
                    data.append(part)
                }
            }
            if encrypt {
                guard let box = try AES.GCM.seal(data, using: key, authenticating: aad).combined
                else { throw NoteStore.Failure.unavailable }
                try output.write(contentsOf: box)
            } else {
                let box = try AES.GCM.SealedBox(combined: data)
                try output.write(contentsOf: AES.GCM.open(box, using: key, authenticating: aad))
            }
            offset += count
            progress.completedUnitCount += Int64(count)
        } while offset < file.size
    }

    func save(_ drop: NoteDrop, to url: URL) throws -> ([NoteFile], Int) {
        let files: [NoteFile]
        switch drop {
        case let .bytes(name, data):
            files = [NoteFile(name: name, size: data.count)]
        case let .files(urls):
            files = try urls.map { url in
                try Task.checkCancellation()
                let (handle, size) = try source(url)
                try handle.close()
                return NoteFile(name: url.lastPathComponent, size: size)
            }
        }
        let bytes = try prepare(files, at: url.deletingLastPathComponent(), encrypt: true)
        let output = try destination(url)
        do {
            for (index, file) in files.enumerated() {
                switch drop {
                case let .files(urls):
                    let (input, size) = try source(urls[index])
                    defer { try? input.close() }
                    guard size == file.size else { throw NoteStore.Failure.unavailable }
                    try transfer(file, index: index, input: input, inline: nil, output: output, encrypt: true)
                    guard (try input.read(upToCount: 1) ?? Data()).isEmpty else { throw NoteStore.Failure.unavailable }
                case let .bytes(_, data):
                    try transfer(file, index: index, input: nil, inline: data, output: output, encrypt: true)
                }
            }
            try output.synchronize()
            try output.close()
            return (files, bytes)
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
    }

    func export(_ files: [NoteFile], from url: URL, to folder: URL) throws {
        let bytes = try prepare(files, at: folder, encrypt: false)
        let (input, size) = try source(url)
        defer { try? input.close() }
        guard size == bytes else { throw NoteStore.Failure.unavailable }
        let manager = FileManager.default
        let root = folder.appendingPathComponent("SI-" + UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            for (index, file) in files.enumerated() {
                let output = try destination(root.appendingPathComponent(file.name))
                try transfer(file, index: index, input: input, inline: nil, output: output, encrypt: false)
                try output.close()
            }
            try Task.checkCancellation()
        } catch {
            try? manager.removeItem(at: root)
            throw error
        }
    }
}
