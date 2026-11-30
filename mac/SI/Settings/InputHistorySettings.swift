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
final class InputHistorySettings {
    static let shared = InputHistorySettings(defaults: SettingsDefaults.shared)
    private static let enabledKey = "inputHistory.enabled"

    var enabled: Bool {
        didSet {
            defaults.set(enabled, forKey: Self.enabledKey)
            if enabled != oldValue { generation &+= 1 }
        }
    }

    private(set) var generation: UInt64 = 0
    private(set) var isLoading = true
    private(set) var isClearing = false
    private(set) var isReading = false
    private(set) var isExporting = false
    private var exportedCount: Int?
    var exportNotice: String? {
        exportedCount.map { L10n.format("Exported %ld history records. SI has not sent the file anywhere.", $0) }
    }
    private var exportErrorKey: String?
    var exportError: String? { exportErrorKey.map { L10n.text($0) } }
    private(set) var entries: [InputHistoryEntry] = []
    private(set) var nextCursor: Int64?
    private var errorMessageKey: String?
    var errorMessage: String? { errorMessageKey.map { L10n.text($0) } }
    private var operationErrorKey: String?
    var operationError: String? { operationErrorKey.map { L10n.text($0) } }
    private(set) var pendingOperations = 0
    private(set) var pendingRetryCount = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: InputHistoryStore?
    @ObservationIgnored private let allowsRecording: @MainActor () -> Bool
    @ObservationIgnored private var loadSucceeded = false
    @ObservationIgnored private var hasStarted = false
    @ObservationIgnored private var storageGeneration: UInt64 = 0
    @ObservationIgnored private var readGeneration: UInt64 = 0
    @ObservationIgnored private var pendingWrite: Task<Void, Never>?
    @ObservationIgnored private var failedEntries: [InputHistoryEntry] = []
    @ObservationIgnored private var previousCursors: [Int64?] = []
    @ObservationIgnored private var currentCursor: Int64?

    var canRecord: Bool { enabled && loadSucceeded && !isClearing && errorMessage == nil && allowsRecording() }
    var isSaving: Bool { pendingOperations > 0 }
    var canReopen: Bool { !isLoading && !loadSucceeded && !isClearing }
    var hasPreviousPage: Bool { !previousCursors.isEmpty }

    init(defaults: UserDefaults = .standard, store: InputHistoryStore? = nil, isPreview: Bool = false,
         allowsRecording: @escaping @MainActor () -> Bool = { !IsSecureEventInputEnabled() }) {
        self.defaults = defaults
        self.store = isPreview ? nil : store ?? InputHistoryStore(
            url: URL.applicationSupportDirectory.appending(path: InputHistoryStore.databasePath))
        self.allowsRecording = allowsRecording
        enabled = !isPreview && defaults.bool(forKey: Self.enabledKey)
        if isPreview { isLoading = false; loadSucceeded = true }
    }

    func start() async {
        guard !hasStarted, let store else { return }
        hasStarted = true
        do {
            try await store.prepare()
            loadSucceeded = true
            errorMessageKey = nil
        } catch {
            loadSucceeded = false
            errorMessageKey = "Input history could not be opened. Recording is paused; reopen or clear history to try again. Existing data is kept."
        }
        isLoading = false
    }

    func reopen() async {
        guard canReopen else { return }
        hasStarted = false
        isLoading = true
        await start()
    }

    func record(_ commit: InputCommit, prefix: String = "", suffix: String = "", expectedGeneration: UInt64? = nil, now: Date = .now) {
        guard canRecord, expectedGeneration == nil || expectedGeneration == generation,
              !commit.input.isEmpty, !(prefix + commit.text + suffix).isEmpty else { return }
        enqueueEntry(InputHistoryEntry(commit: commit, prefix: prefix, suffix: suffix, now: now))
    }

    private func enqueueEntry(_ entry: InputHistoryEntry) {
        guard let store else { return }
        let epoch = storageGeneration
        enqueue {
            guard epoch == self.storageGeneration else { return }
            if !self.failedEntries.isEmpty {
                self.retainForRetry(entry)
                return
            }
            do { try await store.append([entry]) }
            catch {
                guard epoch == self.storageGeneration else { return }
                self.retainForRetry(entry)
            }
        }
    }

    func retrySaving() {
        guard !failedEntries.isEmpty, !isClearing, let store else { return }
        let epoch = storageGeneration
        enqueue {
            guard epoch == self.storageGeneration else { return }
            do {
                try await store.append(self.failedEntries)
                self.failedEntries.removeAll()
                self.pendingRetryCount = 0
                self.errorMessageKey = nil
            } catch {
                self.errorMessageKey = "Input history could not be saved. Recording is paused. Retry saving before quitting; pending records are only in memory."
            }
        }
    }

    func remove(id: UUID) {
        guard !isClearing, let store else { return }
        let epoch = storageGeneration
        enqueue {
            guard epoch == self.storageGeneration else { return }
            do {
                try await store.remove(id: id)
                self.failedEntries.removeAll { $0.id == id }
                self.pendingRetryCount = self.failedEntries.count
                if self.failedEntries.isEmpty && self.loadSucceeded { self.errorMessageKey = nil }
                self.entries.removeAll { $0.id == id }
                self.operationErrorKey = nil
                self.readGeneration &+= 1
                self.isReading = false
            } catch {
                self.operationErrorKey = "The history entry could not be deleted. Please try deleting it again."
            }
        }
    }

    func clear() {
        guard !isLoading, !isClearing, let store else { return }
        storageGeneration &+= 1
        generation &+= 1
        readGeneration &+= 1
        isClearing = true
        isReading = false
        failedEntries.removeAll()
        pendingRetryCount = 0
        enqueue {
            do {
                try await store.clear()
                self.failedEntries.removeAll()
                self.pendingRetryCount = 0
                self.entries.removeAll()
                self.nextCursor = nil
                self.currentCursor = nil
                self.previousCursors.removeAll()
                self.loadSucceeded = true
                self.errorMessageKey = nil
                self.operationErrorKey = nil
            } catch {
                self.loadSucceeded = false
                self.errorMessageKey = "Input history could not be cleared. Recording is paused. Please try clearing it again."
            }
            self.isClearing = false
        }
    }

    func export(to destination: URL) async {
        guard !isExporting, !isLoading, !isClearing, let store else { return }
        isExporting = true
        exportErrorKey = nil
        exportedCount = nil
        // Share the mutation queue so normal termination also waits for accepted exports.
        enqueue {
            defer { self.isExporting = false }
            guard self.loadSucceeded, self.failedEntries.isEmpty, !self.isClearing else {
                self.exportErrorKey = "History could not be exported. Resolve pending save errors or wait for clearing to finish, then try again."
                return
            }
            do {
                let count = try await store.export(to: destination)
                self.exportedCount = count
            } catch {
                self.exportErrorKey = "History export failed. Existing history and any previous destination file are kept. Check the JSONL destination and history storage before retrying."
            }
        }
        await pendingWrite?.value
    }

    func refresh(search: String = "") async {
        previousCursors.removeAll()
        await loadPage(before: nil, search: search)
    }

    func nextPage(search: String) async {
        guard let nextCursor, !isReading else { return }
        previousCursors.append(currentCursor)
        await loadPage(before: nextCursor, search: search)
    }

    func previousPage(search: String) async {
        guard !previousCursors.isEmpty, !isReading else { return }
        let cursor = previousCursors.removeLast()
        await loadPage(before: cursor, search: search)
    }

    func flush() async { await pendingWrite?.value }

    private func loadPage(before cursor: Int64?, search: String) async {
        guard !isClearing, let store else { return }
        readGeneration &+= 1
        let request = readGeneration
        isReading = true
        await pendingWrite?.value
        guard request == readGeneration, !isClearing else { return }
        do {
            let page = try await store.page(before: cursor, search: search)
            guard request == readGeneration else { return }
            entries = page.entries
            nextCursor = page.nextCursor
            currentCursor = cursor
            operationErrorKey = nil
        } catch {
            guard request == readGeneration else { return }
            loadSucceeded = false
            errorMessageKey = "Input history could not be opened. Recording is paused; reopen or clear history to try again. Existing data is kept."
        }
        isReading = false
    }

    private func retainForRetry(_ entry: InputHistoryEntry) {
        failedEntries.append(entry)
        pendingRetryCount = failedEntries.count
        errorMessageKey = "Input history could not be saved. Recording is paused. Retry saving before quitting; pending records are only in memory."
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = pendingWrite
        pendingOperations += 1
        pendingWrite = Task {
            await previous?.value
            await operation()
            pendingOperations -= 1
        }
    }
}
