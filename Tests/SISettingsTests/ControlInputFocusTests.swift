import Foundation
import Testing
@testable import SISettings

private actor ControlInputReadGate {
    private var pending: [Int: CheckedContinuation<ControlInputSnapshot?, Never>] = [:]
    private(set) var count = 0

    func read() async -> ControlInputSnapshot? {
        let index = count
        count += 1
        return await withCheckedContinuation { pending[index] = $0 }
    }

    func finish(_ index: Int, _ result: ControlInputSnapshot?) { pending.removeValue(forKey: index)?.resume(returning: result) }
    func stop() {
        let reads = pending.values
        pending.removeAll()
        for read in reads { read.resume(returning: nil) }
    }
}

@MainActor
private final class ControlInputFocusFixture {
    let settings: LanguageSettings
    let gate = ControlInputReadGate()
    let client = NSObject()
    var application: ControlInputFocus.Application? = .init(pid: 42, launch: Date(timeIntervalSince1970: 1), bundle: "org.example.editor")
    var allowed = true
    var changes: [Bool] = []
    lazy var focus = makeFocus()

    private func makeFocus() -> ControlInputFocus {
        let gate = self.gate
        let environment = ControlInputFocus.Environment(
            application: { [weak self] in self?.application }, allowed: { [weak self] in self?.allowed == true },
            read: { _ in await gate.read() }, stop: { await gate.stop() })
        return ControlInputFocus(settings: settings, environment: environment)
    }

    init(defaults: UserDefaults) {
        settings = LanguageSettings(defaults: defaults)
        settings.rememberControlInput = true
    }

    func bind(_ object: NSObject? = nil) {
        focus.bind(client: object ?? client, application: "org.example.editor") { [weak self] in self?.changes.append($0) }
    }

    func waitForRead(_ count: Int) async {
        for _ in 0..<500 {
            if await gate.count >= count { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("The synthetic focus read did not start")
    }

    func waitForChange(_ count: Int) async {
        for _ in 0..<500 {
            if changes.count >= count { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("The synthetic focus result was not delivered")
    }

    func finishRead(_ index: Int, _ result: ControlInputSnapshot?) async {
        let nextChange = changes.count + 1
        let generation = settings.controlInputGeneration
        await gate.finish(index, result)
        for _ in 0..<500 {
            if changes.count >= nextChange || settings.controlInputGeneration != generation { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("The synthetic restore or save did not finish")
    }
}

@MainActor
struct ControlInputFocusTests {
    private let keyA = "v4:" + String(repeating: "a", count: 64)
    private let keyB = "v4:" + String(repeating: "b", count: 64)

    @Test func settingsFocusNeverReadsSIOrRemembersItsSearchField() async throws {
        let suite = "SI.ControlFocusSelfExclusionTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        var applications: [ControlInputFocus.Application] = [
            .init(pid: ProcessInfo.processInfo.processIdentifier, launch: nil, bundle: "org.example.editor"),
            .init(pid: 42, launch: nil, bundle: "com.caterm.inputmethod.si"),
            .init(pid: 43, launch: nil, bundle: "com.caterm.si")
        ]
        if let ownBundle = Bundle.main.bundleIdentifier {
            applications.append(.init(pid: 44, launch: nil, bundle: ownBundle))
        }
        for application in applications {
            f.application = application
            f.focus.bind(client: f.client, application: application.bundle) { [weak f] in f?.changes.append($0) }
            f.focus.focusMayHaveChanged(process: application.pid)
            f.focus.toggle()
            #expect(f.focus.usesDirectInput(in: application.bundle))
            f.focus.toggle()
            await Task.yield()
            #expect(await f.gate.count == 0)
            #expect(!f.focus.usesDirectInput(in: application.bundle))
        }
        #expect(f.settings.controlInputKeys.isEmpty)
        #expect(f.settings.passthroughApplications.isEmpty)
        // Moving back to an ordinary app still starts a focus read.
        f.application = .init(pid: 42, launch: nil, bundle: "org.example.editor")
        f.bind()
        await f.waitForRead(1)
        await f.gate.finish(0, nil)
        await f.focus.stop()
    }

    @Test func focusReaderRejectsOwnProcessBeforeAXObservation() async {
        let reader = ControlInputReader()
        let snapshot = await reader.read(pid: ProcessInfo.processInfo.processIdentifier, launch: nil,
                                         bundle: "com.caterm.inputmethod.si")
        #expect(snapshot == nil)
        await reader.stop()
    }

    @Test func switchingWithoutAccessibilityIsImmediateAndNeverSavesAnAppRule() async throws {
        let suite = "SI.ControlFocusWithoutAXTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.allowed = false
        f.bind()
        f.focus.toggle()
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(!f.focus.usesDirectInput(in: "org.example.other"))
        f.focus.toggle()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(await f.gate.count == 0)
        #expect(f.settings.controlInputKeys.isEmpty)
        #expect(f.settings.passthroughApplications.isEmpty)
        f.focus.unbind(client: f.client)
        f.bind()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.focus.stop()
    }

    @Test func aClientChangeDuringTheImmediateSwitchCannotSaveIntoTheNewClient() async throws {
        let suite = "SI.ControlFocusReentrantSwitchTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        let nextClient = NSObject()
        f.focus.bind(client: f.client, application: "org.example.editor") { changed in
            f.changes.append(changed)
            if f.focus.usesDirectInput(in: "org.example.editor") { f.bind(nextClient) }
        }
        await f.waitForRead(1)
        await f.finishRead(0, .init(instance: UUID(), key: keyA))
        f.focus.toggle()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        await f.finishRead(1, .init(instance: UUID(), key: keyB))
        #expect(await f.gate.count == 2) // Only the new client's restore, never a stale save.
        #expect(f.settings.controlInputKeys.isEmpty)
        await f.focus.stop()
    }

    @Test func unreadableIdentityIsNotRetriedAndCannotUndoTheImmediateSwitch() async throws {
        let suite = "SI.ControlFocusUnreadableTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.bind()
        await f.waitForRead(1)
        f.focus.toggle()
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys.isEmpty)
        await f.waitForRead(2)
        await f.gate.finish(1, nil)
        // Even a valid result from before the shortcut must not save or replace its choice.
        await f.gate.finish(0, .init(instance: UUID(), key: keyA))
        f.focus.start()
        try await Task.sleep(for: .milliseconds(650))
        #expect(await f.gate.count == 2)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys.isEmpty)
        #expect(f.settings.passthroughApplications.isEmpty)
        f.focus.focusMayHaveChanged()
        await f.waitForRead(3)
        await f.gate.finish(2, nil)
        try await Task.sleep(for: .milliseconds(20))
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(4) // A new explicit shortcut makes its own single save attempt.
        await f.focus.stop()
    }

    @Test func failedRememberingCannotRestoreEnglishOverAnExplicitConversionChoice() async throws {
        let suite = "SI.ControlFocusImmediateConversionTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        let area = ControlInputSnapshot(instance: UUID(), key: keyA)
        f.settings.setControlPassthrough(true, key: keyA)
        f.bind()
        await f.waitForRead(1)
        await f.finishRead(0, area)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        await f.gate.finish(1, nil)
        try await Task.sleep(for: .milliseconds(20))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(3)
        await f.finishRead(2, area)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA]) // The failed save did not change the old preference.
        f.focus.focusMayHaveChanged()
        await f.waitForRead(4)
        await f.finishRead(3, .init(instance: UUID(), key: keyB))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(5)
        await f.finishRead(4, area)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        await f.focus.stop()
    }

    @Test(arguments: [false, true])
    func focusOrClientChangesDiscardAnUnrememberedChoiceAndItsPendingSave(newClient: Bool) async throws {
        let suite = "SI.ControlFocusImmediateInvalidationTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.bind()
        await f.waitForRead(1)
        await f.finishRead(0, .init(instance: UUID(), key: keyA))
        f.focus.toggle()
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        let nextClient = NSObject()
        if newClient { f.bind(nextClient) }
        else { f.focus.focusMayHaveChanged() }
        #expect(f.focus.usesDirectInput(in: "org.example.editor") == !newClient)
        await f.waitForRead(3)
        await f.gate.finish(1, .init(instance: UUID(), key: keyA))
        await f.finishRead(2, .init(instance: UUID(), key: keyB))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys.isEmpty)
        await f.focus.stop()
    }

    @Test func browserNavigationWithAReusedHostDoesNotCarryWebsiteChoices() async throws {
        let suite = "SI.BrowserFocusTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        let bundle = "com.apple.Safari"
        f.application = .init(pid: 42, launch: Date(timeIntervalSince1970: 1), bundle: bundle)
        let path: [ControlInputIdentity.Node] = [
            .init(role: "AXTextArea", domIdentifier: "composer"),
            .init(role: "AXWebArea"), .init(role: "AXWindow")
        ]
        let a = try #require(ControlInputIdentity(application: bundle, path: path,
                                                 webAreaOrigins: ["https://example.com"]).persistentKey)
        let b = try #require(ControlInputIdentity(application: bundle, path: path,
                                                 webAreaOrigins: ["https://other.example"]).persistentKey)
        f.settings.setControlPassthrough(true, key: a)
        let instance = UUID()
        f.focus.bind(client: f.client, application: bundle) { [weak f] in f?.changes.append($0) }
        await f.waitForRead(1)
        await f.finishRead(0, .init(instance: instance, key: a))
        #expect(f.focus.usesDirectInput(in: bundle))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(2)
        await f.finishRead(1, .init(instance: instance, key: b))
        #expect(!f.focus.usesDirectInput(in: bundle))
        #expect(f.changes.last == true)
        f.focus.focusMayHaveChanged()
        await f.waitForRead(3)
        await f.gate.finish(2, nil) // Unreadable/unsupported origin must not inherit a website rule.
        try await Task.sleep(for: .milliseconds(20))
        #expect(!f.focus.usesDirectInput(in: bundle))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(4)
        await f.finishRead(3, .init(instance: instance, key: a))
        #expect(f.focus.usesDirectInput(in: bundle))
        await f.focus.stop()
    }

    @Test func shortcutsRememberOnlyTheFocusedAreaAndAppRulesWin() async throws {
        let suite = "SI.ControlFocusTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        let a = ControlInputSnapshot(instance: UUID(), key: keyA)
        let b = ControlInputSnapshot(instance: a.instance, key: keyB) // A host can reuse an AX object for another field.
        f.settings.setControlPassthrough(true, key: keyA)
        f.bind()
        await f.waitForRead(1)
        await f.finishRead(0, a)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(!f.focus.usesDirectInput(in: "org.example.other"))
        f.focus.focusMayHaveChanged(process: 99) // An obsolete observer belongs to another process.
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.focusMayHaveChanged()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        await f.finishRead(1, b)
        #expect(f.changes.last == true)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        await f.waitForRead(3)
        let notifications = f.changes.count
        await f.finishRead(2, b)
        #expect(f.changes.count == notifications) // Saving does not reapply the current mode.
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA, keyB])
        #expect(f.settings.passthroughApplications.isEmpty)
        f.focus.toggle()
        await f.waitForRead(4)
        await f.finishRead(3, b)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.settings.setPassthrough(true, for: "org.example.editor")
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        await f.waitForRead(5)
        await f.finishRead(4, b)
        #expect(!f.settings.usesPassthrough(in: "org.example.editor"))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA])
        await f.focus.stop()
    }

    @Test func appEnglishModeCanSwitchBackEvenWhenTheAreaAlsoRemembersEnglish() async throws {
        let suite = "SI.ControlFocusAppToggleTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.settings.setControlPassthrough(true, key: keyA)
        f.settings.setPassthrough(true, for: "org.example.editor")
        f.bind()
        await f.waitForRead(1)
        let area = ControlInputSnapshot(instance: UUID(), key: keyA)
        await f.finishRead(0, area)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        await f.finishRead(1, area)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        let restored = LanguageSettings(defaults: defaults)
        #expect(!restored.usesPassthrough(in: "org.example.editor"))
        #expect(!restored.usesControlPassthrough(key: keyA))
        #expect(restored.rememberControlInput)
        #expect(!defaults.bool(forKey: "inputHistory.enabled"))
        await f.focus.stop()
    }

    @Test func aNewAppRuleRejectsAnOlderPendingShortcutChoice() async throws {
        let suite = "SI.ControlFocusNewerAppRuleTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.settings.setControlPassthrough(true, key: keyA)
        f.settings.setPassthrough(true, for: "org.example.editor")
        f.bind()
        await f.waitForRead(1)
        let area = ControlInputSnapshot(instance: UUID(), key: keyA)
        await f.finishRead(0, area)
        f.focus.toggle()
        await f.waitForRead(2)
        f.settings.setPassthrough(true, for: "org.example.editor")
        await f.gate.finish(1, area)
        await f.focus.stop()
        #expect(f.settings.usesPassthrough(in: "org.example.editor"))
        #expect(f.settings.usesControlPassthrough(key: keyA))
    }

    @Test func clearDisableAndPermissionLossRejectPendingShortcutWrites() async throws {
        for action in ["clear", "disable", "permission"] {
            let suite = "SI.ControlFocusInvalidationTests.\(UUID())"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let f = ControlInputFocusFixture(defaults: defaults)
            f.bind()
            await f.waitForRead(1)
            await f.gate.finish(0, .init(instance: UUID(), key: keyA))
            await f.waitForChange(1)
            f.focus.toggle()
            await f.waitForRead(2)
            switch action {
            case "clear": f.settings.clearControlInput()
            case "disable": f.settings.rememberControlInput = false
            default: f.allowed = false
            }
            await f.gate.finish(1, .init(instance: UUID(), key: keyA))
            await f.focus.stop() // Wait for serialized cleanup; an obsolete read cannot write afterwards.
            #expect(f.settings.controlInputKeys.isEmpty)
            #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        }
    }

    @Test func scopedChoiceChangesEvenWhenHostInstanceIsReused() async throws {
        let suite = "SI.ControlScopeTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        let instance = UUID()
        func scoped(_ title: String) throws -> String {
            try #require(ControlInputIdentity(application: "org.example.reusedHost", path: [
                .init(role: "AXTextArea", siblingIndex: 0, title: title),
                .init(role: "AXWindow", subrole: "AXStandardWindow", title: "Synthetic App")
            ]).persistentKey)
        }
        let a = try scoped("Synthetic A")
        let b = try scoped("Synthetic B")
        f.settings.setControlPassthrough(true, key: a)
        f.bind()
        await f.waitForRead(1)
        await f.finishRead(0, .init(instance: instance, key: a))
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(2)
        await f.finishRead(1, .init(instance: instance, key: b))
        #expect(f.changes.last == true)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.focusMayHaveChanged()
        await f.waitForRead(3)
        await f.finishRead(2, .init(instance: instance, key: a))
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [a])
        #expect(LanguageSettings(defaults: defaults).usesControlPassthrough(key: a))
        await f.focus.stop()
    }

    @Test func obsoleteClientResultCannotApplyToNewClientAndUnknownIDsStayTransient() async throws {
        let suite = "SI.ControlFocusClientTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.settings.setControlPassthrough(true, key: keyA)
        f.bind()
        await f.waitForRead(1)
        let nextClient = NSObject()
        f.bind(nextClient)
        await f.waitForRead(2)
        let transient = ControlInputSnapshot(instance: UUID(), key: nil)
        await f.finishRead(1, transient)
        await f.gate.finish(0, .init(instance: UUID(), key: keyA))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        await f.waitForRead(3)
        await f.gate.finish(2, transient)
        try await Task.sleep(for: .milliseconds(20))
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA])
        f.focus.focusMayHaveChanged()
        await f.waitForRead(4)
        await f.finishRead(3, .init(instance: UUID(), key: nil))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.focus.stop()
    }

    @Test func twoFastNonrepeatedShortcutsCancelEachOther() async throws {
        let suite = "SI.ControlFocusDoubleToggleTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let f = ControlInputFocusFixture(defaults: defaults)
        f.bind()
        await f.waitForRead(1)
        let snapshot = ControlInputSnapshot(instance: UUID(), key: keyA)
        await f.finishRead(0, snapshot)
        f.focus.toggle()
        await f.waitForRead(2)
        f.focus.toggle()
        await f.waitForRead(3)
        await f.finishRead(2, snapshot)
        await f.gate.finish(1, snapshot)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys.isEmpty)
        await f.focus.stop()
    }
}
