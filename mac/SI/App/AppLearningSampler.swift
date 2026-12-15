import AppKit
import ApplicationServices
import Carbon

@MainActor
final class AppLearningSampler {
    static let shared = AppLearningSampler()
    private let settings = AppLearningSettings.shared
    private var timer: Task<Void, Never>?
    private var stopping = false

    func start() {
        settings.onConfigurationChanged = { [weak self] in self?.restart() }
        Task { await settings.load() }
        restart()
    }

    private func restart() {
        let previous = timer
        previous?.cancel()
        let generation = settings.generation
        let reset = !settings.enabled
        let disabledApplications = settings.disabledApplications
        timer = Task {
            await previous?.value
            if reset { await settings.store.resetSessions() }
            else { await settings.store.resetSessions(in: disabledApplications) }
            guard !Task.isCancelled, !stopping else { return }
            guard settings.enabled else { return }
            var nextCheck = ContinuousClock.now.advanced(by: AppLearningActivityGate.pollInterval)
            while !Task.isCancelled, !stopping, settings.enabled, settings.generation == generation {
                do { try await Task.sleep(until: nextCheck, clock: .continuous) } catch { return }
                guard !Task.isCancelled, !stopping, settings.enabled, settings.generation == generation else { return }
                // kCGAnyInputEventType includes keyboard, mouse movement/dragging and scrolling.
                // Read only HID idle time; no event tap, event payload or monitoring permission.
                guard let anyInput = CGEventType(rawValue: UInt32.max) else { return }
                let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: anyInput)
                if AppLearningActivityGate.shouldSample(idleSeconds: idle) {
                    await sample(generation: generation)
                }
                // Keep the scheduled cadence and skip missed ticks after slow captures or sleep.
                let now = ContinuousClock.now
                repeat {
                    nextCheck = nextCheck.advanced(by: AppLearningActivityGate.pollInterval)
                } while nextCheck <= now
            }
        }
    }

    private func sample(generation: UInt64) async {
        settings.refreshPermission()
        let context = AppLearningContext.shared
        guard !Task.isCancelled, context.hasClient,
              let bundle = context.bundle, settings.canSample(in: bundle),
              let app = NSWorkspace.shared.frontmostApplication, app.bundleIdentifier == bundle,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier, !IsSecureEventInputEnabled(),
              let window = AppLearningWindow.frontWindow(pid: app.processIdentifier) else { return }
        let epoch = context.generation
        let pid = app.processIdentifier
        let launch = app.launchDate
        let valid: @MainActor @Sendable () -> Bool = { [weak self] in
            guard let self else { return false }
            return !self.stopping && self.settings.canSample(in: bundle) && self.settings.generation == generation
                && AXIsProcessTrusted() && !IsSecureEventInputEnabled()
                && context.hasClient && context.generation == epoch && context.bundle == bundle
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
                && NSWorkspace.shared.frontmostApplication?.launchDate == launch
                && AppLearningWindow.frontWindow(pid: pid)?.id == window.id
        }
        settings.sampling(true)
        defer { settings.sampling(false) }
        do {
            let storageGeneration = await settings.store.generation()
            guard valid(), !Task.isCancelled else { return }
            let snapshot = try await AppLearningCapture(pid: pid, validate: valid).capture()
            guard valid(), !Task.isCancelled else { return }
            let changed = try await settings.store.observe(bundle: bundle, paragraphs: snapshot.paragraphs,
                                                           expectedGeneration: storageGeneration)
            guard settings.generation == generation else { return }
            await settings.sampled(changed: changed)
        } catch is AppLearningCapture.Failure {
            if settings.generation == generation { settings.skipped() }
        } catch is CancellationError {
            return
        } catch {
            if settings.generation == generation { settings.failed() }
        }
    }

    func shutdown() async {
        stopping = true
        timer?.cancel()
        await timer?.value
        await settings.store.resetSessions()
    }
}
