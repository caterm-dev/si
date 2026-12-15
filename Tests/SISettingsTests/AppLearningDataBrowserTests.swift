import Foundation
import Testing
import SICore
import SIStorage
@testable import SISettings

@MainActor
struct AppLearningDataBrowserTests {
    @Test func browsingWithLearningDisabledAndDeletingPreserveConsentAndInvalidateOldSelection() async throws {
        let suite = "si-app-browser-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.settings"
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world"])
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { false })
        let browser = AppLearningDataBrowser(bundle: bundle, settings: settings)
        await browser.refresh()
        #expect(!settings.enabled && !settings.permissionGranted)
        #expect(!browser.entries.isEmpty && browser.errorMessage == nil)
        browser.selection = browser.entries.first?.id
        #expect(browser.deletion != nil)
        browser.kind = .grams
        #expect(browser.deletion == nil)
        await browser.refresh()
        browser.selection = browser.entries.first?.id
        let deletion = try #require(browser.deletion)
        let generation = settings.generation
        await browser.delete(deletion)
        #expect(settings.generation > generation && settings.dataRevision == 1)
        #expect(!settings.enabled && !defaults.bool(forKey: "appLearning.enabled"))
        #expect(browser.errorMessage == nil && browser.selection == nil)
        #expect(!browser.entries.contains { $0.words == deletion.entry.words })
        #expect(browser.wordCount > 0)
        await settings.clear(bundle: bundle)
        browser.savedDataChanged()
        #expect(browser.entries.isEmpty && browser.deletion == nil && browser.errorMessage != nil)
        browser.close()
        await browser.refresh()
        #expect(browser.entries.isEmpty)
        #expect(try await store.profiles().isEmpty)
    }

    @Test func staleBackgroundLearningRequiresRefreshWithoutPausingLearning() async throws {
        let suite = "si-app-browser-stale-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.stale"
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world"])
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        settings.enabled = true
        let browser = AppLearningDataBrowser(bundle: bundle, settings: settings)
        await browser.refresh()
        browser.selection = browser.entries.first?.id
        let deletion = try #require(browser.deletion)
        _ = try await store.observe(bundle: bundle, paragraphs: ["hello world hello"])
        await browser.delete(deletion)
        #expect(browser.entries.isEmpty && browser.errorMessage != nil)
        #expect(settings.canSample && settings.errorMessage == nil)
        await browser.refresh()
        #expect(browser.errorMessage == nil && !browser.entries.isEmpty)
        let pending = Task { await browser.refresh() }
        await Task.yield()
        browser.close()
        await pending.value
        #expect(browser.entries.isEmpty && !browser.isLoading && browser.deletion == nil)
    }
}
