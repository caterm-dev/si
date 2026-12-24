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
                settings.refreshPermission()
                if settings.canSample {
                    settings.beginCheck()
                    if AppLearningActivityGate.shouldSample(idleSeconds: idle) {
                        await sample(generation: generation)
                    } else {
                        settings.skipped(.idle)
                    }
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
        guard !IsSecureEventInputEnabled() else { return settings.skipped(.secure) }
        guard let app = NSWorkspace.shared.frontmostApplication, !app.isTerminated,
              let bundle = app.bundleIdentifier, !bundle.isEmpty else { return settings.skipped(.unavailable) }
        guard settings.canSample(in: bundle) else { return settings.skipped(.excluded) }
        guard let target = foregroundTarget(app) else { return settings.skipped(.unavailable) }
        let valid: @MainActor @Sendable () -> Bool = { [weak self] in
            guard let self, !self.stopping, !Task.isCancelled, self.settings.generation == generation,
                  self.settings.canSample(in: bundle), AXIsProcessTrusted(), !IsSecureEventInputEnabled(),
                  !app.isTerminated, let current = NSWorkspace.shared.frontmostApplication else { return false }
            return self.foregroundTarget(current) == target
        }
        settings.sampling(true)
        defer { settings.sampling(false) }
        do {
            let storageGeneration = await settings.store.generation()
            guard valid() else { throw AppLearningCapture.Failure.obsolete }
            let snapshot = try await AppLearningCapture(pid: target.pid, validate: valid).capture()
            guard valid() else { throw AppLearningCapture.Failure.obsolete }
            let observation = try await settings.store.observeWithReport(bundle: target.bundle, paragraphs: snapshot.paragraphs,
                                                                        expectedGeneration: storageGeneration)
            guard settings.generation == generation else { return }
            await settings.sampled(observation, paragraphs: snapshot.paragraphs.count)
        } catch let failure as AppLearningCapture.Failure {
            guard !Task.isCancelled, settings.generation == generation else { return }
            switch failure {
            case .secure: settings.skipped(.secure)
            case .obsolete: settings.skipped(.obsolete)
            case .unavailable, .incomplete: settings.skipped(.readFailed)
            }
        } catch is CancellationError {
            return
        } catch {
            if settings.generation == generation { settings.failed() }
        }
    }

    private func foregroundTarget(_ app: NSRunningApplication) -> AppLearningWindow.Target? {
        let pid = app.processIdentifier
        return AppLearningWindow.Target(bundle: app.bundleIdentifier, pid: pid, launch: app.launchDate,
                                        window: AppLearningWindow.frontWindow(pid: pid))
    }

    func shutdown() async {
        stopping = true
        timer?.cancel()
        await timer?.value
        await settings.store.resetSessions()
    }
}
