import Foundation
import Observation
import Carbon
#if SWIFT_PACKAGE
import SICore
import SILocalization
import SIStorage
#endif

@MainActor
@Observable
final class ApplicationMemorySettings {
    static let shared = ApplicationMemorySettings(defaults: SettingsDefaults.shared)
    static let vocabularyKey = "applicationMemory.vocabularyEnabled"

    var vocabularyEnabled: Bool {
        didSet {
            defaults.set(vocabularyEnabled, forKey: Self.vocabularyKey)
            if vocabularyEnabled != oldValue { invalidateConsent() }
        }
    }
    private(set) var memory = ApplicationMemory()
    private(set) var generation: UInt64 = 0
    private(set) var isLoading = true
    private(set) var isSaving = false
    private var errorMessageKey: String?
    var errorMessage: String? { errorMessageKey.map { L10n.text($0) } }
    private(set) var hasLegacyLearningData = false
    private(set) var isRemovingLegacyData = false
    private var legacyRemovalErrorKey: String?
    var legacyRemovalError: String? { legacyRemovalErrorKey.map { L10n.text($0) } }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: ApplicationMemoryStore?
    @ObservationIgnored private let allowsRecording: @MainActor () -> Bool
    @ObservationIgnored private var sharedSnapshot: ApplicationMemorySnapshot?
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var legacyRemoval: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var loadSucceeded = false

    var canRetrySaving: Bool { loadSucceeded && errorMessage != nil }

    init(defaults: UserDefaults = .standard, store: ApplicationMemoryStore? = nil, isPreview: Bool = false,
         allowsRecording: @escaping @MainActor () -> Bool = { !IsSecureEventInputEnabled() }) {
        self.defaults = defaults
        self.allowsRecording = allowsRecording
        vocabularyEnabled = !isPreview && defaults.bool(forKey: Self.vocabularyKey)
        self.store = isPreview ? nil : store ?? ApplicationMemoryStore(
            url: URL.applicationSupportDirectory.appending(path: "SI/Personalization/application-memory-v1.json"),
            legacyLearningURL: URL.applicationSupportDirectory.appending(path: "SI/Personalization/preferences-v1.json")
        )
        if isPreview { isLoading = false; loadSucceeded = true }
        else {
            defaults.removeObject(forKey: "applicationMemory.vocabularyExclusions")
            defaults.removeObject(forKey: "applicationMemory.historyEnabled")
            defaults.removeObject(forKey: "applicationMemory.historyExclusions")
        }
    }

    func start() async {
        guard !hasStarted, let store else { return }
        hasStarted = true
        hasLegacyLearningData = await store.hasLegacyLearningData()
        do {
            memory = try await store.load()
            loadSucceeded = true
        } catch {
            errorMessageKey = "Personal Learning data could not be opened. Clear personal learning data to start again."
        }
        isLoading = false
        invalidateConsent()
    }

    var usesVocabulary: Bool {
        vocabularyEnabled && loadSucceeded && allowsRecording()
    }

    func snapshot(sentenceModel: SentenceLearningModel? = nil) -> ApplicationMemorySnapshot {
        // Observe consent invalidation even when a cached snapshot is returned to SwiftUI.
        _ = generation
        let usesSavedVocabulary = vocabularyEnabled && loadSucceeded
        guard (usesSavedVocabulary || sentenceModel != nil), allowsRecording() else { return .empty }
        if let sharedSnapshot, sharedSnapshot.sentenceModel === sentenceModel { return sharedSnapshot }
        let snapshot = memory.snapshot(vocabularyEnabled: usesSavedVocabulary, sentenceModel: sentenceModel)
        sharedSnapshot = snapshot
        return snapshot
    }

    func recordVocabulary(_ commit: InputCommit) {
        guard usesVocabulary, memory.recordVocabulary(commit) else { return }
        sharedSnapshot = nil
        scheduleSave()
    }

    func removeVocabulary(id: String) {
        guard loadSucceeded else { return }
        memory.removeVocabulary(id: id)
        invalidateConsent()
        scheduleSave(immediate: true)
    }

    var canClearAll: Bool {
        !isLoading && (!memory.vocabulary.isEmpty || errorMessage != nil)
    }

    func clearAll() {
        guard canClearAll else { return }
        pendingWrite?.cancel()
        memory = ApplicationMemory()
        invalidateConsent()
        revision += 1
        let currentRevision = revision
        isSaving = true
        // Pause until deletion succeeds, including when recovering an unreadable archive.
        loadSucceeded = false
        pendingWrite = Task {
            do {
                try await store?.erase(revision: currentRevision)
                guard revision == currentRevision else { return }
                loadSucceeded = true
                errorMessageKey = nil
                isSaving = false
            } catch {
                guard revision == currentRevision else { return }
                errorMessageKey = "Learning data could not be cleared. Recording and suggestions remain paused; retry clearing."
                isSaving = false
            }
        }
    }

    func clearLegacyLearningData() {
        guard hasLegacyLearningData, !isRemovingLegacyData, let store else { return }
        isRemovingLegacyData = true
        legacyRemovalErrorKey = nil
        legacyRemoval = Task {
            do {
                try await store.eraseLegacyLearningData()
                hasLegacyLearningData = false
                defaults.removeObject(forKey: "personalization.enabled")
                defaults.removeObject(forKey: "personalization.contextEnabled")
            } catch {
                legacyRemovalErrorKey = "Old shared learning data could not be deleted. Please retry."
            }
            isRemovingLegacyData = false
        }
    }

    func flush() async {
        await legacyRemoval?.value
        await pendingWrite?.value
        guard loadSucceeded else { return }
        scheduleSave(immediate: true)
        await pendingWrite?.value
    }

    private func invalidateConsent() {
        generation &+= 1
        sharedSnapshot = nil
    }

    private func scheduleSave(immediate: Bool = false) {
        pendingWrite?.cancel()
        revision += 1
        let currentRevision = revision
        let snapshot = memory
        isSaving = true
        pendingWrite = Task {
            if !immediate {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            do {
                try await store?.save(snapshot, revision: currentRevision)
                guard revision == currentRevision else { return }
                errorMessageKey = nil
                isSaving = false
            } catch {
                guard revision == currentRevision else { return }
                errorMessageKey = "Personal Learning changes could not be saved. They remain in memory; retry saving before quitting."
                isSaving = false
            }
        }
    }
}
