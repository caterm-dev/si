import ApplicationServices
import Foundation
import Observation
import Carbon
#if SWIFT_PACKAGE
import SICore
import SIStorage
import SILocalization
#endif

@MainActor
@Observable
final class AppLearningSettings {
    static let shared = AppLearningSettings(defaults: SettingsDefaults.shared,
        store: AppLearningStore(root: URL.applicationSupportDirectory.appending(path: "SI/AppLearning")))
    var enabled: Bool {
        didSet {
            guard enabled != oldValue else { return }
            defaults.set(enabled, forKey: "appLearning.enabled")
            generation &+= 1
            invalidateConversion()
            refreshPermission()
            onConfigurationChanged?()
        }
    }
    private(set) var disabledApplications: Set<String>
    private(set) var permissionGranted = false
    private(set) var generation: UInt64 = 0
    private(set) var dataRevision: UInt64 = 0
    private(set) var profiles: [AppLearningStore.Profile] = []
    private var errorMessageKey: String?
    var errorMessage: String? { errorMessageKey.map { L10n.text($0) } }
    private(set) var isClearing = false
    private(set) var isSampling = false
    private(set) var lastSample: Date?
    private var statusKey = "Waiting for computer activity. Samples are at least 30 seconds apart."
    var status: String { L10n.text(statusKey) }
    @ObservationIgnored let store: AppLearningStore
    @ObservationIgnored var onConfigurationChanged: (@MainActor () -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let checkPermission: @MainActor () -> Bool
    @ObservationIgnored private let allowsConversion: @MainActor () -> Bool
    @ObservationIgnored private var conversionBundle: String?
    @ObservationIgnored private var conversionUser: SentenceLearningModel?
    @ObservationIgnored private var conversionModel: SentenceLearningModel?
    @ObservationIgnored private var conversionGeneration: UInt64 = 0
    @ObservationIgnored private var conversionRevision: UInt64 = 0
    @ObservationIgnored private var conversionRequest = UUID()
    @ObservationIgnored private(set) var conversionLoad: Task<Void, Never>?

    init(defaults: UserDefaults, store: AppLearningStore,
         checkPermission: @escaping @MainActor () -> Bool = { AXIsProcessTrusted() },
         allowsConversion: @escaping @MainActor () -> Bool = { !IsSecureEventInputEnabled() }) {
        self.defaults = defaults
        self.store = store
        self.checkPermission = checkPermission
        self.allowsConversion = allowsConversion
        enabled = defaults.bool(forKey: "appLearning.enabled")
        disabledApplications = Set(defaults.stringArray(forKey: "appLearning.disabledApplications") ?? [])
        refreshPermission()
    }

    func isEnabled(in application: String) -> Bool { !disabledApplications.contains(application) }

    func setEnabled(_ enabled: Bool, for application: String) {
        guard !application.isEmpty, enabled != isEnabled(in: application) else { return }
        if enabled { disabledApplications.remove(application) }
        else { disabledApplications.insert(application) }
        defaults.set(disabledApplications.sorted(), forKey: "appLearning.disabledApplications")
        generation &+= 1
        invalidateConversion()
        onConfigurationChanged?()
    }

    var canSample: Bool { enabled && permissionGranted && !isClearing && errorMessage == nil }

    /// Window sampling follows application rules, independently of the focused control's input mode.
    func canSample(in application: String, languages: LanguageSettings = .shared) -> Bool {
        canSample && isEnabled(in: application) && application != Bundle.main.bundleIdentifier
            && application != "com.caterm.inputmethod.si" && application != "com.caterm.si"
            && !languages.usesPassthrough(in: application)
    }

    /// Returns immediately. One active-app decoder is prepared on the storage actor;
    /// typing keeps the global model until a current load completes. AX trust only gates capture.
    func modelForInput(bundle: String?, userModel: SentenceLearningModel?) -> SentenceLearningModel? {
        guard enabled, !isClearing, errorMessage == nil, allowsConversion(), let bundle, !bundle.isEmpty, isEnabled(in: bundle) else {
            invalidateConversion()
            return userModel
        }
        if conversionBundle == bundle, conversionUser === userModel,
           conversionGeneration == generation, conversionRevision == dataRevision {
            return conversionModel ?? userModel
        }
        invalidateConversion()
        conversionBundle = bundle
        conversionUser = userModel
        conversionGeneration = generation
        conversionRevision = dataRevision
        let request = conversionRequest
        let epoch = generation
        let revision = dataRevision
        conversionLoad = Task {
            do {
                let loaded = try await store.conversionModel(bundle: bundle, userModel: userModel)
                guard !Task.isCancelled, conversionRequest == request, generation == epoch,
                      dataRevision == revision, enabled, !isClearing, isEnabled(in: bundle) else { return }
                guard allowsConversion() else { invalidateConversion(); return }
                conversionModel = loaded
            } catch {
                guard !Task.isCancelled, conversionRequest == request, generation == epoch, dataRevision == revision else { return }
                failed()
            }
        }
        return userModel
    }

    private func invalidateConversion() {
        guard conversionBundle != nil || conversionLoad != nil || conversionModel != nil else { return }
        conversionRequest = UUID()
        conversionLoad?.cancel()
        conversionLoad = nil
        conversionModel = nil
        conversionUser = nil
        conversionBundle = nil
    }

    func refreshPermission() { permissionGranted = checkPermission() }

    func load() async {
        let epoch = generation
        do {
            let loaded = try await store.profiles()
            if epoch == generation { profiles = loaded }
        }
        catch { failed() }
    }

    func sampling(_ value: Bool) { isSampling = value }

    func sampled(changed: Bool) async {
        if changed { dataRevision &+= 1; invalidateConversion() }
        lastSample = .now
        statusKey = changed ? "App vocabulary and word grams saved." : "Unchanged text was not counted again."
        await load()
    }

    func skipped() { statusKey = "No complete eligible AX snapshot was available. This sample was skipped." }

    func failed() {
        invalidateConversion()
        errorMessageKey = "App Learning is paused because data could not be opened or saved. Retry or clear its data."
    }

    func retry() {
        errorMessageKey = nil
        generation &+= 1
        invalidateConversion()
        onConfigurationChanged?()
        Task { await load() }
    }

    func clear(bundle: String? = nil) async {
        guard !isClearing else { return }
        isClearing = true
        generation &+= 1
        invalidateConversion()
        onConfigurationChanged?()
        defer { isClearing = false; dataRevision &+= 1 }
        do {
            try await store.clear(bundle: bundle)
            errorMessageKey = nil
            profiles = try await store.profiles()
        } catch { failed() }
    }

    func deleteData(snapshot: UUID, kind: AppLearningDataKind, id: Int) async throws {
        guard !isClearing else { throw AppLearningStore.Failure.staleSnapshot }
        isClearing = true
        generation &+= 1
        invalidateConversion()
        onConfigurationChanged?()
        defer { isClearing = false; dataRevision &+= 1 }
        do {
            try await store.deleteData(snapshot, kind: kind, id: id)
            profiles = try await store.profiles()
        } catch AppLearningStore.Failure.staleSnapshot {
            throw AppLearningStore.Failure.staleSnapshot
        } catch {
            failed()
            throw error
        }
    }
}
