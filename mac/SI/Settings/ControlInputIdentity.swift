import CryptoKit
import Foundation

/// Transient AX metadata only. Values, selected text, titles and coordinates are not identity inputs.
struct ControlInputIdentity: Sendable {
    struct Node: Codable, Equatable, Sendable {
        let role: String
        var subrole = ""
        var identifier = ""
        var domIdentifier = ""
        var classes: [String] = []
        var siblingIndex: Int?
    }

    let application: String
    var websiteOrigin: String?
    /// Focused control first, followed by its ancestors and a window-role boundary.
    let path: [Node]

    var persistentKey: String? {
        guard !application.isEmpty, let control = path.first,
              ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(control.role),
              !path.contains(where: { $0.subrole == "AXSecureTextField" })
        else { return nil }
        let anchored = path.contains { !$0.identifier.isEmpty || !$0.domIdentifier.isEmpty || !$0.classes.isEmpty }
        let completeStructure = path.count >= 2 && path.last?.role == "AXWindow"
            && path.dropLast().allSatisfy { $0.siblingIndex != nil || !$0.identifier.isEmpty || !$0.domIdentifier.isEmpty }
        guard anchored || completeStructure else { return nil }
        // A versioned, length-delimited encoding avoids ambiguous concatenation and Swift's random Hasher seed.
        struct Payload: Encodable {
            let version: Int
            let application: String
            let origin: String?
            let path: [Node]
        }
        let normalized = path.map { node in
            var node = node
            node.classes = Array(Set(node.classes)).sorted()
            // Stable identifiers take precedence over layout positions.
            if !node.identifier.isEmpty || !node.domIdentifier.isEmpty {
                node.siblingIndex = nil
                node.classes = []
            }
            return node
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(Payload(version: 1, application: application,
                                                     origin: websiteOrigin, path: normalized)) else { return nil }
        return "v1:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isValidKey(_ key: String) -> Bool {
        key.hasPrefix("v1:") && key.utf8.count == 67
            && key.dropFirst(3).utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var parts = URLComponents()
        parts.scheme = scheme
        parts.host = host
        parts.port = url.port
        if (scheme == "https" && parts.port == 443) || (scheme == "http" && parts.port == 80) { parts.port = nil }
        return parts.string
    }
}
