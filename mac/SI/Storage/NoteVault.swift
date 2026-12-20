import CryptoKit
import CSIRust
import Foundation
import Security

struct NoteVaultLocation: Codable, Sendable {
    let folder: URL
    let id: UUID

    static let filename = "Secure Notes.sivault"

    static func validatePackage(_ folder: URL) throws {
        guard folder.isFileURL, folder.pathExtension.lowercased() == "sivault" else {
            throw NoteStore.Failure.unavailable
        }
        let values = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw NoteStore.Failure.unavailable }
    }

    static func regularFile(_ url: URL, limit: Int = Int.max) throws -> Int {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size >= 0, size <= limit else { throw NoteStore.Failure.unavailable }
        return size
    }
}

/// Format 1 fixes the KDF parameters in the bridge. Untrusted packages cannot choose the memory cost.
struct NoteVaultHeader: Codable {
    let version: Int
    let id: UUID
    let salt: Data
    let wrappedKey: Data
    let authentication: Data

    // A cached data key must also detect damage to the password recovery metadata.
    private static func metadataKey(_ key: SymmetricKey, id: UUID) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: key, info: Data("SI/header/1/\(id)".utf8), outputByteCount: 32)
    }

    func verify(using key: SymmetricKey) throws {
        guard HMAC<SHA256>.isValidAuthenticationCode(authentication, authenticating: salt + wrappedKey,
                                                     using: Self.metadataKey(key, id: id))
        else { throw NoteStore.Failure.unavailable }
    }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        guard !password.isEmpty, salt.count == 16 else { throw NoteStore.Failure.invalidPassword }
        var bytes = Data(password.utf8)
        var output = Data(count: 32)
        defer {
            bytes.resetBytes(in: 0..<bytes.count)
            output.resetBytes(in: 0..<output.count)
        }
        let success = output.withUnsafeMutableBytes { (result: UnsafeMutableRawBufferPointer) in
            bytes.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
                si_vault_derive_key(input.bindMemory(to: UInt8.self).baseAddress, input.count,
                                    Array(salt), result.bindMemory(to: UInt8.self).baseAddress)
            }
        }
        guard success else {
            throw NoteStore.Failure.unavailable
        }
        return SymmetricKey(data: output)
    }

    init(id: UUID, key: SymmetricKey, password: String) throws {
        guard password.count >= 12, !password.allSatisfy(\.isWhitespace) else {
            throw NoteStore.Failure.shortPassword
        }
        version = 1
        self.id = id
        salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let wrappingKey = try Self.derive(password, salt: salt)
        let box = try key.withUnsafeBytes {
            try AES.GCM.seal(Data($0), using: wrappingKey, authenticating: Data("SI/vault/1/\(id)".utf8))
        }
        guard let combined = box.combined else { throw NoteStore.Failure.unavailable }
        wrappedKey = combined
        authentication = Data(HMAC<SHA256>.authenticationCode(for: salt + combined,
                                                               using: Self.metadataKey(key, id: id)))
    }

    func unlock(_ password: String) throws -> SymmetricKey {
        let wrappingKey = try Self.derive(password, salt: salt)
        let box = try AES.GCM.SealedBox(combined: wrappedKey)
        guard var bytes = try? AES.GCM.open(box, using: wrappingKey, authenticating: Data("SI/vault/1/\(id)".utf8)),
              bytes.count == 32 else { throw NoteStore.Failure.invalidPassword }
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        let key = SymmetricKey(data: bytes)
        try verify(using: key)
        return key
    }

    static func read(_ folder: URL) throws -> Self {
        try NoteVaultLocation.validatePackage(folder)
        let url = folder.appending(path: "vault.json")
        _ = try NoteVaultLocation.regularFile(url, limit: 4096)
        let header = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard header.version == 1, header.salt.count == 16, header.wrappedKey.count == 60
        else { throw NoteStore.Failure.unavailable }
        return header
    }

    func write(_ folder: URL) throws {
        try JSONEncoder().encode(self).write(to: folder.appending(path: "vault.json"), options: .atomic)
    }
}

enum NoteKeychain {
    private static func query(_ account: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "com.caterm.si.secure-notes",
         kSecAttrAccount as String: account]
    }

    static func read(_ account: String) throws -> SymmetricKey? {
        var request = query(account)
        request[kSecReturnData as String] = true
        var item: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let bytes = item as? Data, bytes.count == 32 else {
            throw NoteStore.Failure.unavailable
        }
        return SymmetricKey(data: bytes)
    }

    static func remember(_ key: SymmetricKey, account: String) throws {
        if let existing = try read(account) {
            guard existing == key else { throw NoteStore.Failure.unavailable }
            return
        }
        var request = query(account)
        request[kSecValueData as String] = key.withUnsafeBytes { Data($0) }
        guard SecItemAdd(request as CFDictionary, nil) == errSecSuccess else {
            throw NoteStore.Failure.unavailable
        }
    }
}
