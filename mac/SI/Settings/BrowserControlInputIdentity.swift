import CryptoKit
import Foundation

/// Shared browser policy; other applications retain the generic title-path identity.
enum BrowserControlInputIdentity {
    private static let applications: Set<String> = [
        "com.apple.Safari", "com.apple.SafariTechnologyPreview",
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.dev", "com.google.Chrome.canary",
        "org.chromium.Chromium",
        "com.microsoft.edgemac", "com.microsoft.edgemac.Beta", "com.microsoft.edgemac.Dev", "com.microsoft.edgemac.Canary",
        "com.brave.Browser", "com.brave.Browser.beta", "com.brave.Browser.nightly",
        "org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly",
        "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"
    ]

    static func applies(to application: String) -> Bool { applications.contains(application) }

    static func origin(of value: String) -> String? {
        guard value.utf8.count <= 8_192, let url = URLComponents(string: value),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = url.port
        if (scheme == "https" && origin.port == 443) || (scheme == "http" && origin.port == 80) {
            origin.port = nil
        }
        return origin.string
    }

    static func hasIdentifier(_ node: ControlInputIdentity.Node) -> Bool {
        !node.identifier.isEmpty || !node.domIdentifier.isEmpty
    }

    static func persistentKey(application: String, path: [ControlInputIdentity.Node], origins: [String?]) -> String? {
        let webAreas = path.indices.filter { path[$0].role == "AXWebArea" }
        guard origins.count == webAreas.count,
              origins.allSatisfy({ value in value.map { origin(of: $0) == $0 } ?? false }),
              let control = path.first else { return nil }
        // An incomplete browser AX tree must not turn an unknown page field into a global
        // browser rule. Only an exposed toolbar proves the website-independent chrome scope.
        guard !webAreas.isEmpty || path.dropFirst().contains(where: { $0.role == "AXToolbar" }) else { return nil }
        // Browser chrome is independent of the active tab. Web controls exclude browser/window metadata.
        let boundary = webAreas.first ?? path.count - 1
        guard boundary > 0 else { return nil }
        let ancestors = Array(path[1..<boundary])
        let anchor = ancestors.firstIndex(where: hasIdentifier)
        let context: [ControlInputIdentity.Node]
        if hasIdentifier(control) {
            context = anchor.map { [ancestors[$0]] } ?? []
        } else {
            // Classes alone are not unique: retain the bounded structural path through the nearest ID.
            context = anchor.map { Array(ancestors[...$0]) } ?? ancestors
            guard ([control] + context).allSatisfy({ hasIdentifier($0) || $0.siblingIndex != nil }) else { return nil }
        }
        struct Payload: Encodable {
            let version = 5
            let application: String
            let kind: String
            let origins: [String?]
            let control: ControlInputIdentity.Node
            let context: [ControlInputIdentity.Node]
        }
        func normalized(_ node: ControlInputIdentity.Node) -> ControlInputIdentity.Node {
            var node = node
            node.title = ""
            node.classes = Array(Set(node.classes)).sorted()
            if hasIdentifier(node) {
                node.siblingIndex = nil
                node.classes = []
            }
            return node
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(Payload(application: application, kind: webAreas.isEmpty ? "chrome" : "web",
                                                     origins: origins, control: normalized(control), context: context.map(normalized)))
        else { return nil }
        return "v5:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
