import Foundation
import Testing
import SIStorage
import SICore
@testable import SISettings

@MainActor
struct AppLearningSettingsTests {
    private final class Permission { var allowed = false }

    @Test func samplingReportsOnlyNewChineseOccurrencesAndResetsWithConsent() async throws {
        let suite = "si-sampling-details-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        settings.enabled = true
        func read(_ paragraphs: [String]) async throws {
            settings.beginCheck()
            let report = try await store.observeWithReport(bundle: "org.example.reader", paragraphs: paragraphs)
            await settings.sampled(report, paragraphs: paragraphs.count)
        }

        try await read([])
        #expect(settings.diagnostics.outcome == .empty)
        try await read(["hello"])
        #expect(settings.diagnostics.outcome == .noChinese)
        #expect(settings.diagnostics.lastLearning == nil)
        #expect(settings.diagnostics.lastMatchedWords == 0)
        try await read(["hello", "甲 乙 甲"])
        #expect(settings.diagnostics.outcome == .learned)
        let learned = try #require(settings.diagnostics.lastLearning)
        #expect(settings.diagnostics.lastMatchedWords == 3)
        #expect(settings.diagnostics.lastParagraphs == 2)
        try await read(["甲 乙 甲", "hello"])
        #expect(settings.diagnostics.outcome == .unchanged)
        try await read(["甲 乙 甲", "world"])
        #expect(settings.diagnostics.outcome == .noChinese)
        #expect(settings.diagnostics.noChinese == 2)
        #expect(settings.diagnostics.lastLearning == learned)
        for reason in [AppLearningDiagnostics.Outcome.idle, .excluded, .readFailed, .obsolete, .secure] {
            settings.beginCheck()
            settings.skipped(reason)
            #expect(settings.diagnostics.outcome == reason)
        }
        #expect(settings.diagnostics.checks == 10)
        #expect(settings.diagnostics.reads == 5)
        #expect(settings.diagnostics.exclusions == 1)
        #expect(settings.diagnostics.readFailures == 1)
        #expect(settings.diagnostics.lastCheck != nil)
        let reopened = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        #expect(reopened.diagnostics.checks == 0)
        settings.enabled = false
        #expect(settings.diagnostics.checks == 0)
        #expect(settings.diagnostics.lastLearning == nil)
        settings.enabled = true
        try await read(["甲"])
        await settings.clear()
        #expect(settings.diagnostics.lastCheck == nil)
        #expect(settings.diagnostics.lastMatchedWords == nil)
    }

    @Test func windowSamplingAlwaysExcludesSIApplicationIdentities() throws {
        let suite = "si-app-learning-self-exclusion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let languages = LanguageSettings(defaults: defaults)
        let settings = AppLearningSettings(defaults: defaults, store: AppLearningStore(root: root),
                                           checkPermission: { true })
        settings.enabled = true
        #expect(settings.canSample)
        #expect(!settings.canSample(in: "", languages: languages))
        #expect(settings.canSample(in: "org.example.browser", languages: languages))
        var identities = ["com.caterm.inputmethod.si", "com.caterm.si"]
        if let ownIdentity = Bundle.main.bundleIdentifier { identities.append(ownIdentity) }
        for identity in identities {
            #expect(!languages.usesPassthrough(in: identity))
            #expect(!settings.canSample(in: identity, languages: languages))
        }
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func windowSamplingIgnoresControlEnglishModeButHonorsApplicationRules() throws {
        let suite = "si-app-learning-input-mode-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let languages = LanguageSettings(defaults: defaults)
        let permission = Permission()
        permission.allowed = true
        let settings = AppLearningSettings(defaults: defaults, store: AppLearningStore(root: root),
                                           checkPermission: { permission.allowed })
        let application = "org.example.browser"
        let control = "v5:" + String(repeating: "a", count: 64)
        settings.enabled = true
        #expect(settings.canSample(in: application, languages: languages))

        languages.rememberControlInput = true
        languages.setControlPassthrough(true, key: control)
        #expect(languages.usesControlPassthrough(key: control))
        #expect(settings.canSample(in: application, languages: languages))
        languages.controlInputContextDidChange()
        #expect(settings.canSample(in: application, languages: languages))
        languages.setControlPassthrough(false, key: control)
        #expect(settings.canSample(in: application, languages: languages))

        // Revalidation must still reject a newly excluded application.
        languages.setPassthrough(true, for: application)
        #expect(!settings.canSample(in: application, languages: languages))
        #expect(settings.canSample(in: "org.example.other", languages: languages))
        languages.setPassthrough(false, for: application)
        #expect(settings.canSample(in: application, languages: languages))
        permission.allowed = false
        settings.refreshPermission()
        #expect(!settings.canSample(in: application, languages: languages))
        permission.allowed = true
        settings.refreshPermission()
        settings.enabled = false
        #expect(!settings.canSample(in: application, languages: languages))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func perAppDisablingPersistsIndependentlyAndInvalidatesSampling() async throws {
        let suite = "si-app-exclusions-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let languages = LanguageSettings(defaults: defaults)
        let store = AppLearningStore(root: root)
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        let bundle = "org.example.one"
        var changes = 0
        settings.onConfigurationChanged = { changes += 1 }
        #expect(settings.isEnabled(in: bundle))
        #expect(settings.isEnabled(in: "org.example.two"))
        let epoch = settings.generation
        settings.setEnabled(false, for: bundle)
        #expect(!settings.enabled)
        #expect(settings.generation > epoch && changes == 1)
        settings.setEnabled(false, for: bundle)
        settings.setEnabled(false, for: "")
        #expect(changes == 1)
        settings.enabled = true
        #expect(!settings.isEnabled(in: bundle))
        #expect(settings.isEnabled(in: "org.example.two"))
        #expect(settings.canSample && !settings.canSample(in: bundle, languages: languages))
        #expect(settings.canSample(in: "org.example.two", languages: languages))
        #expect(!languages.usesPassthrough(in: bundle))
        #expect(!defaults.bool(forKey: "applicationMemory.enabled"))
        let restored = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        #expect(restored.enabled && !restored.isEnabled(in: bundle))
        #expect(!restored.canSample(in: bundle, languages: languages))
        restored.enabled = false
        restored.enabled = true
        await restored.clear()
        #expect(!restored.isEnabled(in: bundle))
        restored.setEnabled(true, for: bundle)
        #expect(restored.canSample(in: bundle, languages: languages))
        let reloaded = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        #expect(reloaded.disabledApplications.isEmpty)
        #expect(reloaded.isEnabled(in: bundle))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func perAppDisablingRejectsPendingModelsKeepsDataAndPreservesGlobalModel() async throws {
        let suite = "si-app-excluded-conversion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        let globalPath = root.appendingPathExtension("si-user")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: globalPath)
        }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.one"
        _ = try await store.observe(bundle: bundle, paragraphs: ["你好 世界"])
        _ = try await store.observe(bundle: "org.example.two", paragraphs: ["世界 你好"])
        let saved = try await store.profile()
        #expect((saved?.words ?? 0) > 0)
        let globalStore = SentenceLearningStore(profile: globalPath)
        _ = try await globalStore.edit(old: nil, new: UserLexiconEntry(text: "WzxGlobal", reading: "wzxglobal", index: 1, count: 10))
        let global = try #require(try await globalStore.load().model)
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true }, allowsConversion: { true })
        settings.enabled = true
        _ = settings.modelForInput(bundle: bundle, userModel: global)
        let pending = settings.conversionLoad
        settings.setEnabled(false, for: bundle)
        await pending?.value
        #expect(settings.modelForInput(bundle: bundle, userModel: global) === global)
        #expect(settings.conversionLoad == nil)
        #expect(has("WzxGlobal", spelling: "wzxglobal", model: global))
        _ = settings.modelForInput(bundle: "org.example.two", userModel: global)
        await settings.conversionLoad?.value
        let other = try #require(settings.modelForInput(bundle: "org.example.two", userModel: global))
        #expect(other !== global)
        #expect(has("WzxGlobal", spelling: "wzxglobal", model: other))
        settings.setEnabled(true, for: bundle)
        _ = settings.modelForInput(bundle: bundle, userModel: global)
        await settings.conversionLoad?.value
        let restored = try #require(settings.modelForInput(bundle: bundle, userModel: global))
        #expect(restored !== global)
        #expect(has("WzxGlobal", spelling: "wzxglobal", model: restored))
        settings.setEnabled(false, for: bundle)
        #expect(settings.modelForInput(bundle: bundle, userModel: global) === global)
        #expect(try await store.profile() == saved)
    }

    @Test func independentConsentRequiresAccessibilityAndDoesNotStartFromOtherFlags() async throws {
        let suite = "si-app-learning-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        defaults.set(true, forKey: "applicationMemory.enabled")
        defaults.set(true, forKey: "sentenceHistory.enabled")
        let permission = Permission()
        let settings = AppLearningSettings(defaults: defaults, store: AppLearningStore(root: root), checkPermission: { permission.allowed })
        #expect(!settings.enabled && !settings.canSample)
        var changed = 0
        settings.onConfigurationChanged = { changed += 1 }
        settings.enabled = true
        #expect(settings.enabled && !settings.canSample && !settings.permissionGranted)
        #expect(defaults.bool(forKey: "appLearning.enabled"))
        permission.allowed = true
        settings.refreshPermission()
        #expect(settings.canSample)
        settings.failed()
        #expect(!settings.canSample && settings.errorMessage != nil)
        settings.retry()
        #expect(settings.canSample)
        settings.enabled = false
        #expect(!settings.canSample)
        #expect(changed == 3)
        #expect(defaults.bool(forKey: "applicationMemory.enabled"))
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func clearInvalidatesPendingWorkWithoutChangingConsent() async throws {
        let suite = "si-app-clear-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true })
        settings.enabled = true
        let generation = settings.generation
        let storage = await store.generation()
        await settings.clear()
        #expect(settings.enabled && settings.canSample)
        #expect(settings.generation > generation)
        do {
            _ = try await store.observe(bundle: "org.example.synthetic", paragraphs: ["你好世界"], expectedGeneration: storage)
            Issue.record("An obsolete snapshot must not recreate cleared app data")
        } catch {}
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func conversionReusesOneModelAcrossAppsWithoutAXPermission() async throws {
        let suite = "si-app-conversion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        _ = try await store.observe(bundle: "org.example.one", paragraphs: ["甲"])
        _ = try await store.observe(bundle: "org.example.two", paragraphs: ["乙"])
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { false }, allowsConversion: { true })
        #expect(settings.modelForInput(bundle: "org.example.one", userModel: nil) == nil)
        #expect(settings.conversionLoad == nil)
        settings.enabled = true
        #expect(!settings.canSample)
        #expect(settings.modelForInput(bundle: "org.example.one", userModel: nil) == nil)
        await settings.conversionLoad?.value
        let one = try #require(settings.modelForInput(bundle: "org.example.one", userModel: nil))
        #expect(has("甲", spelling: "jia", model: one))
        #expect(has("乙", spelling: "yi", model: one))
        #expect(settings.modelForInput(bundle: "org.example.two", userModel: nil) === one)
        #expect(settings.modelForInput(bundle: "org.example.unseen", userModel: nil) === one)
        settings.enabled = false
        #expect(settings.modelForInput(bundle: "org.example.two", userModel: nil) == nil)
        #expect(settings.conversionLoad == nil)
        #expect(try await store.profile() != nil)
    }

    @Test func pendingLoadSurvivesAppSwitchButNotDisableOrClear() async throws {
        let suite = "si-app-conversion-stale-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        _ = try await store.observe(bundle: "org.example.one", paragraphs: ["甲"])
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true }, allowsConversion: { true })
        settings.enabled = true
        _ = settings.modelForInput(bundle: "org.example.one", userModel: nil)
        let first = settings.conversionLoad
        _ = settings.modelForInput(bundle: "org.example.missing", userModel: nil)
        await first?.value
        await settings.conversionLoad?.value
        #expect(settings.modelForInput(bundle: "org.example.missing", userModel: nil) != nil)
        _ = settings.modelForInput(bundle: "org.example.one", userModel: nil)
        let disabled = settings.conversionLoad
        settings.enabled = false
        await disabled?.value
        #expect(settings.modelForInput(bundle: "org.example.one", userModel: nil) == nil)
        settings.enabled = true
        _ = settings.modelForInput(bundle: "org.example.one", userModel: nil)
        let clearing = settings.conversionLoad
        await settings.clear()
        await clearing?.value
        _ = settings.modelForInput(bundle: "org.example.one", userModel: nil)
        await settings.conversionLoad?.value
        #expect(settings.modelForInput(bundle: "org.example.one", userModel: nil) == nil)
        #expect(try await store.profile() == nil)
    }

    @Test func secureInputAndModelChangesInvalidateAppConversion() async throws {
        let suite = "si-app-conversion-refresh-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.one"
        _ = try await store.observe(bundle: bundle, paragraphs: ["甲"])
        let secure = Permission()
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true }, allowsConversion: { !secure.allowed })
        settings.enabled = true
        _ = settings.modelForInput(bundle: bundle, userModel: nil)
        await settings.conversionLoad?.value
        let first = try #require(settings.modelForInput(bundle: bundle, userModel: nil))
        secure.allowed = true
        #expect(settings.modelForInput(bundle: bundle, userModel: nil) == nil)
        secure.allowed = false
        _ = try await store.observe(bundle: bundle, paragraphs: ["乙"])
        await settings.sampled(.published(matchedWords: 1), paragraphs: 1)
        _ = settings.modelForInput(bundle: bundle, userModel: nil)
        await settings.conversionLoad?.value
        let updated = try #require(settings.modelForInput(bundle: bundle, userModel: nil))
        #expect(first !== updated)
        #expect(has("乙", spelling: "yi", model: updated))
        let snapshot = try await store.openData()
        let page = try await store.dataPage(snapshot, kind: .words, search: "甲")
        let row = try #require(page.entries.first)
        try await settings.deleteData(snapshot: snapshot, kind: .words, id: row.id)
        _ = settings.modelForInput(bundle: bundle, userModel: nil)
        await settings.conversionLoad?.value
        let deleted = try #require(settings.modelForInput(bundle: bundle, userModel: nil))
        let remaining = try await store.openData()
        #expect(try await store.dataPage(remaining, kind: .words, search: "甲").total == 0)
        #expect(has("乙", spelling: "yi", model: deleted))
        let userStore = SentenceLearningStore(profile: root.appending(path: "global.si-user"))
        _ = try await userStore.edit(old: nil, new: UserLexiconEntry(text: "WzxGlobal", reading: "wzxglobal", index: 1, count: 10))
        let global = try #require(try await userStore.load().model)
        #expect(settings.modelForInput(bundle: bundle, userModel: global) === global)
        await settings.conversionLoad?.value
        let combined = try #require(settings.modelForInput(bundle: bundle, userModel: global))
        #expect(has("WzxGlobal", spelling: "wzxglobal", model: combined))
        #expect(has("乙", spelling: "yi", model: combined))
        settings.enabled = false
        #expect(settings.modelForInput(bundle: bundle, userModel: global) === global)

    }

    @Test func corruptAppPairPreservesFilesAndFallsBackWithVisibleError() async throws {
        let suite = "si-app-conversion-corrupt-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appending(path: suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        let store = AppLearningStore(root: root)
        let bundle = "org.example.corrupt"
        _ = try await store.observe(bundle: bundle, paragraphs: ["甲"])
        let path = root.appending(path: "shared").appending(path: "app.sigram")
        let corrupt = Data("synthetic invalid gram file".utf8)
        try corrupt.write(to: path)
        let settings = AppLearningSettings(defaults: defaults, store: store, checkPermission: { true }, allowsConversion: { true })
        settings.enabled = true
        #expect(settings.modelForInput(bundle: bundle, userModel: nil) == nil)
        await settings.conversionLoad?.value
        #expect(settings.errorMessage != nil && !settings.canSample)
        #expect(settings.modelForInput(bundle: bundle, userModel: nil) == nil)
        #expect(try Data(contentsOf: path) == corrupt)
        #expect(CandidateEngine().candidates(for: "syntheticUnknownZyq", languages: [.english]).contains { $0.text == "syntheticUnknownZyq" && $0.language == nil })
    }

    private func has(_ text: String, spelling: String, model: SentenceLearningModel) -> Bool {
        let language: InputLanguage = text == "WzxGlobal" ? .english : .simplifiedChinese
        return CandidateEngine().candidates(for: spelling, languages: [language],
            applicationMemory: ApplicationMemorySnapshot(sentenceModel: model)).contains { $0.text == text && $0.language == language }
    }

}
