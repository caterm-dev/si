import AppKit
import ApplicationServices
import Carbon

/// Current input mode and optional focus memory; composition stays in the IMK controller.
@MainActor
final class ControlInputFocus {
    struct Application: Equatable, Sendable {
        let pid: Int32
        let launch: Date?
        let bundle: String
    }
    struct Environment {
        var application: () -> Application?
        var allowed: () -> Bool
        var read: @Sendable (Application) async -> ControlInputSnapshot?
        var stop: @Sendable () async -> Void

        static func live() -> Self {
            let reader = ControlInputReader()
            return Self(application: {
                guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return nil }
                return Application(pid: app.processIdentifier, launch: app.launchDate, bundle: bundle)
            }, allowed: { AXIsProcessTrusted() && !IsSecureEventInputEnabled() },
            read: { await reader.read(pid: $0.pid, launch: $0.launch, bundle: $0.bundle) },
            stop: { await reader.stop() })
        }
    }
    static let shared = ControlInputFocus()
    private let settings: LanguageSettings
    private let environment: Environment
    private var reading: Task<Void, Never>?
    private var saving: Task<Void, Never>?
    private var settingsObserver: NSObjectProtocol?
    private weak var client: AnyObject?
    private var bundle: String?
    private var snapshot: ControlInputSnapshot?
    private var snapshotApplication: Application?
    private var snapshotMemoryGeneration: UInt64 = 0
    private var lastInstance: UUID?
    private var lastKey: String?
    private var temporaryMode: (enabled: Bool, generation: UInt64)?
    private var revision: UInt64 = 0
    private var onChange: ((Bool) -> Void)?

    init(settings: LanguageSettings = .shared, environment: Environment? = nil) {
        self.settings = settings
        self.environment = environment ?? .live()
    }

    func start() {
        guard settingsObserver == nil else { return }
        settingsObserver = NotificationCenter.default.addObserver(forName: LanguageSettings.controlInputDidChange,
            object: settings, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.configurationChanged() }
        }
    }

    func stop() async {
        invalidate()
        temporaryMode = nil
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
        settingsObserver = nil
        await environment.stop()
    }

    func bind(client: AnyObject, application: String?, onChange: @escaping (Bool) -> Void) {
        self.onChange = onChange
        guard self.client !== client || bundle != application else { return }
        invalidate()
        self.client = client
        bundle = application
        lastInstance = nil
        lastKey = nil
        temporaryMode = nil
        restoreFocusedMode()
    }

    func unbind(client: AnyObject?) {
        guard client == nil || self.client === client else { return }
        invalidate()
        self.client = nil
        bundle = nil
        lastInstance = nil
        lastKey = nil
        temporaryMode = nil
        onChange = nil
        Task { await environment.stop() }
    }

    func usesDirectInput(in application: String?) -> Bool {
        if settings.usesPassthrough(in: application) { return true }
        guard settings.rememberControlInput, let application, application == bundle, client != nil else { return false }
        if let temporaryMode, temporaryMode.generation == settings.controlInputGeneration {
            return temporaryMode.enabled
        }
        guard snapshot != nil, snapshotMemoryGeneration == settings.controlInputGeneration,
              environment.allowed(), environment.application() == snapshotApplication else { return false }
        return settings.usesControlPassthrough(key: snapshot?.key)
    }

    /// Apply the choice first. Identifying the area is only a best-effort, one-shot save.
    func toggle() {
        guard settings.rememberControlInput, client != nil, let bundle, !bundle.isEmpty else { return }
        let enabled = !usesDirectInput(in: bundle)
        if settings.usesPassthrough(in: bundle) { settings.setPassthrough(false, for: bundle) }
        if snapshot == nil, temporaryMode == nil {
            lastInstance = nil
            lastKey = nil
        }
        invalidate()
        temporaryMode = (enabled, settings.controlInputGeneration)
        let version = revision
        onChange?(false)
        guard version == revision else { return }
        rememberOnce(enabled)
    }

    func focusMayHaveChanged(process: Int32? = nil) {
        guard settings.rememberControlInput,
              process == nil || process == environment.application()?.pid else { return }
        invalidate()
        // A notification or failed read alone does not establish that the control changed.
        restoreFocusedMode()
    }

    private func configurationChanged() {
        invalidate()
        temporaryMode = nil
        onChange?(false)
        let version = revision
        Task {
            await environment.stop()
            guard version == revision else { return }
            restoreFocusedMode()
        }
    }

    private func invalidate() {
        revision &+= 1
        snapshot = nil
        snapshotApplication = nil
        reading?.cancel()
        reading = nil
        saving?.cancel()
        saving = nil
        settings.controlInputContextDidChange()
    }

    private func eligibleApplication() -> Application? {
        guard settings.rememberControlInput, environment.allowed(), client != nil,
              let bundle, let app = environment.application(), app.bundle == bundle,
              app.pid != ProcessInfo.processInfo.processIdentifier,
              bundle != Bundle.main.bundleIdentifier,
              bundle != "com.caterm.inputmethod.si", bundle != "com.caterm.si" else { return nil }
        return app
    }

    private func isCurrent(_ app: Application, version: UInt64, memoryGeneration: UInt64,
                           clientID: ObjectIdentifier?) -> Bool {
        !Task.isCancelled && version == revision && settings.rememberControlInput
            && settings.controlInputGeneration == memoryGeneration && environment.allowed()
            && client.map(ObjectIdentifier.init) == clientID && bundle == app.bundle
            && environment.application() == app
    }

    private func rememberOnce(_ enabled: Bool) {
        guard let app = eligibleApplication() else { return }
        let version = revision
        let memoryGeneration = settings.controlInputGeneration
        let shortcutGeneration = settings.directInputShortcutGeneration
        let clientID = client.map(ObjectIdentifier.init)
        let read = environment.read
        saving = Task { [weak self] in
            let result = await read(app)
            guard let self else { return }
            defer { if version == revision { saving = nil } }
            guard isCurrent(app, version: version, memoryGeneration: memoryGeneration, clientID: clientID),
                  settings.directInputShortcutGeneration == shortcutGeneration,
                  let result, let key = result.key else { return }
            settings.setControlPassthrough(enabled, key: key)
            temporaryMode = (enabled, settings.controlInputGeneration)
            snapshot = result
            snapshotApplication = app
            snapshotMemoryGeneration = settings.controlInputGeneration
            lastInstance = result.instance
            lastKey = key
        }
    }

    private func restoreFocusedMode() {
        guard reading == nil, saving == nil, let app = eligibleApplication() else { return }
        let version = revision
        let memoryGeneration = settings.controlInputGeneration
        let clientID = client.map(ObjectIdentifier.init)
        let read = environment.read
        reading = Task { [weak self] in
            let result = await read(app)
            guard let self else { return }
            defer { if version == revision { reading = nil } }
            guard isCurrent(app, version: version, memoryGeneration: memoryGeneration, clientID: clientID),
                  let result else { return }
            let changed = lastInstance != nil && (lastInstance != result.instance
                || (lastKey != nil && result.key != nil && lastKey != result.key))
            snapshot = result
            snapshotApplication = app
            snapshotMemoryGeneration = memoryGeneration
            if changed { temporaryMode = nil }
            lastInstance = result.instance
            lastKey = result.key
            settings.controlInputContextDidChange()
            onChange?(changed)
        }
    }
}
