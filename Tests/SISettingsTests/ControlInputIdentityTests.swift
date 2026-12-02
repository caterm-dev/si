import Foundation
import Testing
@testable import SISettings

struct ControlInputIdentityTests {
    private func identity(application: String = "org.example.editor", identifier: String = "composer",
                          parent: String = "chat", index: Int = 0) -> ControlInputIdentity {
        ControlInputIdentity(application: application, path: [
            .init(role: "AXTextArea", identifier: identifier, siblingIndex: index),
            .init(role: "AXGroup", identifier: parent)
        ])
    }

    @Test func combinedIdentityIsDeterministicAndScopedWithoutSavingMetadata() throws {
        let key = try #require(identity().persistentKey)
        #expect(ControlInputIdentity.isValidKey(key))
        #expect(key == identity().persistentKey)
        #expect(!key.contains("composer") && !key.contains("org.example"))
        #expect(key != identity(application: "org.example.browser").persistentKey)
        #expect(key != identity(parent: "terminal").persistentKey)
        #expect(key != identity(identifier: "search").persistentKey)
        #expect(key == identity(index: 8).persistentKey) // An explicit ID survives sibling insertion.
        #expect(identity(identifier: "", index: 0).persistentKey != identity(identifier: "", index: 1).persistentKey)
    }

    @Test func unanchoredAndProtectedControlsDoNotAcquirePersistentIDs() {
        #expect(ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXTextArea")]).persistentKey == nil)
        #expect(ControlInputIdentity(application: "org.example.editor", path: [
            .init(role: "AXTextField", subrole: "AXSecureTextField", identifier: "password")
        ]).persistentKey == nil)
        #expect(ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXButton", identifier: "send")]).persistentKey == nil)
        #expect(!ControlInputIdentity.isValidKey("v1:" + String(repeating: "x", count: 64)))
    }

    @Test func completeStructuralPathsDistinguishUnlabelledFields() throws {
        let window = ControlInputIdentity.Node(role: "AXWindow", subrole: "AXStandardWindow")
        let first = ControlInputIdentity(application: "org.example.form", path: [
            .init(role: "AXTextField", siblingIndex: 0), window
        ])
        let second = ControlInputIdentity(application: "org.example.form", path: [
            .init(role: "AXTextField", siblingIndex: 1), window
        ])
        let firstKey = try #require(first.persistentKey)
        #expect(firstKey != second.persistentKey)
    }

    @Test func domClassesHaveStableOrderAndWebsiteScopeExcludesPathsAndQueries() throws {
        var first = identity()
        first.websiteOrigin = ControlInputIdentity.origin(of: try #require(URL(string: "https://example.test/chat?private=one")))
        var second = identity()
        second.websiteOrigin = ControlInputIdentity.origin(of: try #require(URL(string: "https://example.test:443/other?private=two")))
        #expect(first.persistentKey == second.persistentKey)
        second.websiteOrigin = "https://another.test"
        #expect(first.persistentKey != second.persistentKey)
        #expect(ControlInputIdentity.origin(of: URL(filePath: "/private/example")) == nil)
        let a = ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXTextArea", classes: ["input", "editor", "input"])])
        let b = ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXTextArea", classes: ["editor", "input"])])
        #expect(a.persistentKey == b.persistentKey)
    }
}
