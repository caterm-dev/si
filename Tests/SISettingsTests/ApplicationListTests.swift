import Foundation
import Testing
@testable import SISettings

struct ApplicationListTests {
    @Test func retainsUnavailableRulesAndUsesDiscoveredMetadataWithoutDuplicateRows() {
        let browser = InstalledApplication(id: "org.example.browser", name: "Browser", bundleURL: URL(filePath: "/Applications/Browser.app"))
        let editor = InstalledApplication(id: "org.example.editor", name: "Editor")
        let list = ApplicationList(discovered: [editor, browser, browser],
                                   retaining: [browser.id, "org.example.removed"])
        #expect(list.applications.map(\.id) == [browser.id, editor.id, "org.example.removed"])
        #expect(list.applications.first == browser)
        #expect(list.applications.last?.bundleURL == nil)
        #expect(list.matching("removed", filter: .all, isEnabled: { _ in false }).map(\.id) == ["org.example.removed"])
    }

    @Test func searchAndStateFiltersRespectOppositeFeatureDefaultsAndCurrentRules() {
        let browser = InstalledApplication(id: "org.example.browser", name: "Web Browser")
        let editor = InstalledApplication(id: "org.example.editor", name: "Text Editor")
        let list = ApplicationList(discovered: [editor, browser], retaining: [])
        var rules: Set<String> = []
        let learning: (String) -> Bool = { !rules.contains($0) }
        let english: (String) -> Bool = { rules.contains($0) }
        #expect(list.matching("", filter: .enabled, isEnabled: learning).count == 2)
        #expect(list.matching("", filter: .enabled, isEnabled: english).isEmpty)
        rules.insert(browser.id)
        #expect(list.matching("", filter: .disabled, isEnabled: learning) == [browser])
        #expect(list.matching("", filter: .enabled, isEnabled: english) == [browser])
        #expect(list.matching("  WEB  \n", filter: .enabled, isEnabled: english) == [browser])
        #expect(list.matching("ORG.EXAMPLE.EDITOR", filter: .enabled, isEnabled: learning) == [editor])
        #expect(list.matching("editor", filter: .disabled, isEnabled: learning).isEmpty)
        rules.removeAll()
        #expect(list.matching("browser", filter: .enabled, isEnabled: english).isEmpty)
    }

    @Test func equalNamesUseStableApplicationIdentityToOrderRows() {
        let a = InstalledApplication(id: "org.example.a", name: "Editor")
        let b = InstalledApplication(id: "org.example.b", name: "Editor")
        #expect(ApplicationList(discovered: [b, a], retaining: []).applications == [a, b])
        #expect(ApplicationList(discovered: [a, b], retaining: []).applications == [a, b])
    }
}
