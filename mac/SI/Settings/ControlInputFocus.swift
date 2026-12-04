import AppKit
import ApplicationServices
import Carbon

/// Focus metadata only; composition and candidate state remain in the IMK controller.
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
        var read: @Sendable (Application, Bool) async -> ControlInputSnapshot?
        var stop: @Sendable () async -> Void

        static func live() -> Self {
            let reader = ControlInputReader()
            return Self(application: {
                guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return nil }
                return Application(pid: app.processIdentifier, launch: app.launchDate, bundle: bundle)
            }, allowed: { AXIsProcessTrusted() && !IsSecureEventInputEnabled() },
            read: { await reader.read(pid: $0.pid, launch: $0.launch, bundle: $0.bundle, refreshIdentity: $1) },
            stop: { await reader.stop() })
        }
    }
    static let shared = ControlInputFocus()
    private let settings: LanguageSettings
    private let environment: Environment
    private var timer: Task<Void, Never>?
    private var reading: Task<Void, Never>?
    private var settingsObserver: NSObjectProtocol?
    private weak var client: AnyObject?
    private var bundle: String?
    private var snapshot: ControlInputSnapshot?
    private var snapshotApplication: Application?
    private var snapshotMemoryGeneration: UInt64 = 0
    private var lastInstance: UUID?
    private var lastKey: String?
    private var temporaryDirectInput = false
    private enum PendingMode {
        case toggle
        case set(Bool)

        var toggled: Self? {
            switch self {
            case .toggle: nil
            case .set(let value): .set(!value)
            }
        }

        func resolve(current: Bool) -> Bool {
            switch self {
            case .toggle: !current
            case .set(let value): value
            }
        }
    }
    private var pendingMode: PendingMode?
    private var needsIdentityRead = true
    private var revision: UInt64 = 0
    private var onChange: ((Bool) -> Void)?

    init(settings: LanguageSettings = .shared, environment: Environment? = nil) {
        self.settings = settings
        self.environment = environment ?? .live()
    }

    func start() {
        guard timer == nil else { return }
        settingsObserver = NotificationCenter.default.addObserver(forName: LanguageSettings.controlInputDidChange,
            object: settings, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.configurationChanged() }
        }
        timer = Task { [weak self] in
            while !Task.isCancelled {
                self?.refresh()
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    func stop() async {
        timer?.cancel()
        timer = nil
        invalidate()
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
        temporaryDirectInput = false
        refresh()
    }

    func unbind(client: AnyObject?) {
        guard client == nil || self.client === client else { return }
        invalidate()
        self.client = nil
        bundle = nil
        lastInstance = nil
        lastKey = nil
        temporaryDirectInput = false
        onChange = nil
        Task { await environment.stop() }
    }

    func usesDirectInput(in application: String?) -> Bool {
        if settings.usesPassthrough(in: application) { return true }
        guard settings.rememberControlInput, let application, application == bundle, client != nil,
              snapshot != nil, snapshotMemoryGeneration == settings.controlInputGeneration,
              environment.allowed(), environment.application() == snapshotApplication else { return false }
        return temporaryDirectInput || settings.usesControlPassthrough(key: snapshot?.key)
    }

    /// Resolve focus again rather than saving a shortcut against a potentially stale cached control.
    func toggle() {
        guard settings.rememberControlInput else { return }
        if let bundle, settings.usesPassthrough(in: bundle) {
            // Application rules are editable mode choices, never a shortcut lock.
            settings.setPassthrough(false, for: bundle)
            pendingMode = .set(false)
        } else if let pendingMode {
            self.pendingMode = pendingMode.toggled
        } else {
            pendingMode = .toggle
        }
        refresh(toggle: true)
    }

    func focusMayHaveChanged(process: Int32? = nil) {
        guard settings.rememberControlInput,
              process == nil || process == environment.application()?.pid else { return }
        invalidate()
        refresh()
    }

    private func configurationChanged() {
        invalidate()
        temporaryDirectInput = false
        onChange?(false)
        Task {
            await environment.stop()
            refresh()
        }
    }

    private func invalidate() {
        revision &+= 1
        snapshot = nil
        snapshotApplication = nil
        reading?.cancel()
        reading = nil
        pendingMode = nil
        needsIdentityRead = true
        settings.controlInputContextDidChange()
    }

    private func refresh(toggle: Bool = false) {
        guard settings.rememberControlInput, environment.allowed(), client != nil,
              let bundle, let app = environment.application(), app.bundle == bundle,
              app.pid != ProcessInfo.processInfo.processIdentifier,
              bundle != Bundle.main.bundleIdentifier,
              bundle != "com.caterm.inputmethod.si", bundle != "com.caterm.si" else {
            if snapshot != nil || reading != nil {
                invalidate()
                temporaryDirectInput = false
                onChange?(false)
                Task { await environment.stop() }
            }
            pendingMode = nil
            return
        }
        if toggle {
            reading?.cancel()
            reading = nil
            revision &+= 1
        }
        guard reading == nil else { return }
        let version = revision
        let memoryGeneration = settings.controlInputGeneration
        let requestedMode = pendingMode
        let modeGeneration = settings.configurationGeneration
        let refreshIdentity = toggle || needsIdentityRead
        let clientID = client.map(ObjectIdentifier.init)
        let read = environment.read
        reading = Task { [weak self] in
            let result = await read(app, refreshIdentity)
            defer {
                if let self, version == self.revision {
                    self.reading = nil
                    self.pendingMode = nil
                }
            }
            guard let self, !Task.isCancelled, version == revision,
                  settings.rememberControlInput, settings.controlInputGeneration == memoryGeneration, environment.allowed(),
                  self.client.map(ObjectIdentifier.init) == clientID, self.bundle == bundle,
                  environment.application() == app else { return }
            if requestedMode != nil, settings.configurationGeneration != modeGeneration { return }
            reading = nil
            pendingMode = nil
            let changed = result.map { next in
                lastInstance != nil && (lastInstance != next.instance
                    || (lastKey != nil && next.key != nil && lastKey != next.key))
            } ?? false
            let previousKey = snapshot?.key
            let previousInstance = snapshot?.instance
            snapshot = result
            needsIdentityRead = result == nil
            snapshotApplication = result == nil ? nil : app
            if changed || result == nil { temporaryDirectInput = false }
            if let result {
                lastInstance = result.instance
                lastKey = result.key
            }
            if let requestedMode, let result {
                if let key = result.key {
                    settings.setControlPassthrough(requestedMode.resolve(current: settings.usesControlPassthrough(key: key)), key: key)
                } else {
                    temporaryDirectInput = requestedMode.resolve(current: temporaryDirectInput)
                }
            }
            snapshotMemoryGeneration = settings.controlInputGeneration
            if toggle || changed || previousKey != result?.key || previousInstance != result?.instance {
                settings.controlInputContextDidChange()
                onChange?(changed)
            }
        }
    }
}
