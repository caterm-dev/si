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
            read: { _, _ in await gate.read() }, stop: { await gate.stop() })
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
}

@MainActor
struct ControlInputFocusTests {
    private let keyA = "v1:" + String(repeating: "a", count: 64)
    private let keyB = "v1:" + String(repeating: "b", count: 64)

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
        await f.gate.finish(0, a)
        await f.waitForChange(1)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(!f.focus.usesDirectInput(in: "org.example.other"))
        f.focus.focusMayHaveChanged(process: 99) // An obsolete observer belongs to another process.
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.focusMayHaveChanged()
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        await f.waitForRead(2)
        await f.gate.finish(1, b)
        await f.waitForChange(2)
        #expect(f.changes.last == true)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        await f.waitForRead(3)
        await f.gate.finish(2, b)
        await f.waitForChange(3)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA, keyB])
        #expect(f.settings.passthroughApplications.isEmpty)
        f.focus.toggle()
        await f.waitForRead(4)
        await f.gate.finish(3, b)
        await f.waitForChange(4)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.settings.setPassthrough(true, for: "org.example.editor")
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        #expect(f.settings.usesPassthrough(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA])
        await f.focus.stop()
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
        await f.gate.finish(1, transient)
        await f.waitForChange(1)
        await f.gate.finish(0, .init(instance: UUID(), key: keyA))
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        f.focus.toggle()
        await f.waitForRead(3)
        await f.gate.finish(2, transient)
        await f.waitForChange(2)
        #expect(f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys == [keyA])
        f.focus.focusMayHaveChanged()
        await f.waitForRead(4)
        await f.gate.finish(3, .init(instance: UUID(), key: nil))
        await f.waitForChange(3)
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
        await f.gate.finish(0, snapshot)
        await f.waitForChange(1)
        f.focus.toggle()
        await f.waitForRead(2)
        f.focus.toggle()
        await f.waitForRead(3)
        await f.gate.finish(2, snapshot)
        await f.waitForChange(2)
        await f.gate.finish(1, snapshot)
        #expect(!f.focus.usesDirectInput(in: "org.example.editor"))
        #expect(f.settings.controlInputKeys.isEmpty)
        await f.focus.stop()
    }
}
