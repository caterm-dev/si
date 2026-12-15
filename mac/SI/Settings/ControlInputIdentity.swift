import CryptoKit
import Foundation

/// Transient focus-to-window metadata, dispatched to generic or shared browser identity policy.
struct ControlInputIdentity: Sendable {
    static let maximumPathNodes = 128
    static let maximumTitles = 32
    struct Node: Codable, Equatable, Sendable {
        let role: String
        var subrole = ""
        var identifier = ""
        var domIdentifier = ""
        var classes: [String] = []
        var siblingIndex: Int?
        var title = ""
    }

    let application: String
    /// Focused control first, followed by its ancestors and a window-role boundary.
    let path: [Node]
    /// Browser-only origins, in focused-to-window AXWebArea order. Never contains URL paths or queries.
    var webAreaOrigins: [String?] = []

    var persistentKey: String? {
        guard !application.isEmpty, let control = path.first,
              ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"].contains(control.role),
              path.last?.role == "AXWindow", path.count <= Self.maximumPathNodes,
              !path.contains(where: { $0.subrole == "AXSecureTextField" || $0.title.utf8.count > 1_024 })
        else { return nil }
        if BrowserControlInputIdentity.applies(to: application) {
            return BrowserControlInputIdentity.persistentKey(application: application, path: path, origins: webAreaOrigins)
        }
        struct Anchor: Encodable {
            let role: String
            let identifier: String
            let domIdentifier: String
        }
        let scope = path.dropFirst().first { !$0.identifier.isEmpty || !$0.domIdentifier.isEmpty }
            .map { Anchor(role: $0.role, identifier: $0.identifier, domIdentifier: $0.domIdentifier) }
        let titles = path.reversed().map(\.title).filter { !$0.isEmpty }
        guard titles.count <= Self.maximumTitles,
              !control.identifier.isEmpty || !control.domIdentifier.isEmpty || !control.classes.isEmpty
                || control.siblingIndex != nil || scope != nil || !titles.isEmpty else { return nil }
        // A versioned, length-delimited encoding avoids ambiguous concatenation and Swift's random Hasher seed.
        struct Payload: Encodable {
            let version: Int
            let application: String
            let control: Node
            let scope: Anchor?
            let titles: [String]
        }
        var normalized = control
        normalized.title = "" // Titles have their own ordered, length-delimited sequence.
        normalized.classes = Array(Set(control.classes)).sorted()
        if !control.identifier.isEmpty || !control.domIdentifier.isEmpty {
            normalized.siblingIndex = nil
            normalized.classes = []
        } else if !control.classes.isEmpty {
            normalized.siblingIndex = nil
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(Payload(version: 4, application: application,
                                                     control: normalized, scope: scope, titles: titles)) else { return nil }
        return "v4:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isValidKey(_ key: String) -> Bool {
        ["v1:", "v2:", "v3:", "v4:", "v5:"].contains(where: key.hasPrefix) && key.utf8.count == 67
            && key.dropFirst(3).utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}
