import Foundation
import Testing
@testable import SISettings

struct ControlInputIdentityTests {
    private func identity(application: String = "org.example.editor", identifier: String = "composer",
                          parent: String = "chat", index: Int = 0) -> ControlInputIdentity {
        ControlInputIdentity(application: application, path: [
            .init(role: "AXTextArea", identifier: identifier, siblingIndex: index),
            .init(role: "AXGroup", identifier: parent),
            .init(role: "AXWindow", subrole: "AXStandardWindow")
        ])
    }

    @Test func combinedIdentityIsDeterministicAndScopedWithoutSavingMetadata() throws {
        let key = try #require(identity().persistentKey)
        // Captured from the generic encoder before adding browser dispatch.
        #expect(key == "v4:c129d6471e8ee740a3742bb9b307ab7d83859d7e108496145ecfb1331c228772")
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

    @Test func everyApplicationIncludesWindowControlAndAncestorTitles() throws {
        func key(window: String = "Document", ancestor: String = "Conversation", control: String = "Composer") throws -> String {
            try #require(ControlInputIdentity(application: "org.example.reusedHost", path: [
                .init(role: "AXTextArea", identifier: "input", title: control),
                .init(role: "AXGroup", identifier: "pane", title: ancestor),
                .init(role: "AXWindow", subrole: "AXStandardWindow", title: window)
            ]).persistentKey)
        }
        let first = try key()
        #expect(first.hasPrefix("v4:"))
        #expect(ControlInputIdentity.isValidKey(first))
        #expect(first != (try key(window: "Other Document")))
        #expect(first != (try key(ancestor: "Other Conversation")))
        #expect(first != (try key(control: "Other Composer")))
        #expect(first == (try key()))
        #expect(!first.contains("Document") && !first.contains("Composer"))
        #expect(try key(window: "a", control: "bc") != key(window: "ab", control: "c"))
        #expect(try key(window: "a", control: "b") != key(window: "b", control: "a"))
    }

    @Test func genericTitlesDistinguishSharedHostsAndAcceptUntitledWindows() throws {
        func identity(_ titles: [String]) -> ControlInputIdentity {
            ControlInputIdentity(application: "org.example.terminal", path: [
                .init(role: "AXTextArea", siblingIndex: 0, title: titles[0]),
                .init(role: "AXWindow", subrole: "AXStandardWindow", title: titles[1])
            ])
        }
        let empty = try #require(identity(["", ""]).persistentKey)
        #expect(empty != identity(["", "Synthetic Session A"]).persistentKey)
        #expect(identity(["", "Synthetic Session A"]).persistentKey != identity(["", "Synthetic Session B"]).persistentKey)
        #expect(identity(["Synthetic Chat A", "Chat App"]).persistentKey != identity(["Synthetic Chat B", "Chat App"]).persistentKey)
        #expect(identity(["", String(repeating: "x", count: 1_025)]).persistentKey == nil)
        #expect(identity(["", " "]).persistentKey != empty) // Preserve exact title bytes.
        #expect(!ControlInputIdentity.isValidKey("v6:" + String(repeating: "a", count: 64)))
    }

    @Test func domClassesHaveStableOrderWithoutRequiringWebsiteContext() throws {
        let a = ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXTextArea", classes: ["input", "editor", "input"]), .init(role: "AXWindow")])
        let b = ControlInputIdentity(application: "org.example.editor", path: [.init(role: "AXTextArea", classes: ["editor", "input"]), .init(role: "AXWindow")])
        #expect(try #require(a.persistentKey) == b.persistentKey)
    }

    @Test func deepLayoutWrappersDoNotChangeTheEffectiveIdentity() throws {
        let control = ControlInputIdentity.Node(role: "AXTextArea", identifier: "composer", title: "Input")
        let scope = ControlInputIdentity.Node(role: "AXGroup", identifier: "conversation")
        let window = ControlInputIdentity.Node(role: "AXWindow", subrole: "AXStandardWindow", title: "Synthetic Chat")
        let plain = try #require(ControlInputIdentity(application: "org.example.deepApp", path: [control, scope, window]).persistentKey)
        let wrappers = Array(repeating: ControlInputIdentity.Node(role: "AXGroup", classes: ["layout", "spacing"], siblingIndex: 0), count: 31)
        let deep = ControlInputIdentity(application: "org.example.deepApp", path: [control] + wrappers + [scope, window])
        #expect(deep.path.count == 34)
        #expect(deep.persistentKey == plain)
        let withDifferentLayout = ControlInputIdentity(application: "org.example.deepApp", path: [control,
            .init(role: "AXSplitGroup", classes: ["new-layout"], siblingIndex: 7), scope, window])
        #expect(withDifferentLayout.persistentKey == plain)
    }

    @Test func effectiveTitleLimitIsIndependentOfTraversalDepth() throws {
        let control = ControlInputIdentity.Node(role: "AXTextArea", classes: ["editor"])
        let window = ControlInputIdentity.Node(role: "AXWindow", title: "Synthetic Window")
        let blank = ControlInputIdentity.Node(role: "AXGroup")
        let maximumDepth = [control] + Array(repeating: blank, count: ControlInputIdentity.maximumPathNodes - 2) + [window]
        #expect(try #require(ControlInputIdentity(application: "org.example.deepApp", path: maximumDepth).persistentKey).hasPrefix("v4:"))
        #expect(ControlInputIdentity(application: "org.example.deepApp", path: [control] + maximumDepth.dropFirst().dropLast() + [blank, window]).persistentKey == nil)
        let named = ControlInputIdentity.Node(role: "AXGroup", title: "Named Region")
        let maximumTitles = [control] + Array(repeating: named, count: ControlInputIdentity.maximumTitles - 1) + [window]
        #expect(ControlInputIdentity(application: "org.example.deepApp", path: maximumTitles).persistentKey != nil)
        #expect(ControlInputIdentity(application: "org.example.deepApp", path: [control, named] + maximumTitles.dropFirst()).persistentKey == nil)
    }

    @Test func focusedClassesAndIdentifiersSurviveIrrelevantAncestorStyles() throws {
        let first = ControlInputIdentity(application: "org.example.editor", path: [
            .init(role: "AXTextArea", classes: ["editor"], siblingIndex: 0), .init(role: "AXWindow", title: "Window")
        ])
        let second = ControlInputIdentity(application: "org.example.editor", path: [
            .init(role: "AXTextArea", classes: ["editor"], siblingIndex: 3),
            .init(role: "AXGroup", classes: ["unrelated-styles"]), .init(role: "AXWindow", title: "Window")
        ])
        #expect(try #require(first.persistentKey) == second.persistentKey)
    }
}
