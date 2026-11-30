import Foundation
import Observation
#if SWIFT_PACKAGE
import SICore
import SIStorage
import SILocalization
#endif

@MainActor
@Observable
final class AppLearningDataBrowser {
    struct Query: Hashable {
        let kind: AppLearningDataKind
        let search: String
        let ascending: Bool
    }

    struct Deletion {
        let snapshot: UUID
        let kind: AppLearningDataKind
        let entry: AppLearningDataEntry
    }

    let bundle: String
    let settings: AppLearningSettings
    var kind: AppLearningDataKind = .words
    var search = ""
    var ascending = false
    var selection: Int?
    private(set) var entries: [AppLearningDataEntry] = []
    private(set) var total = 0
    private(set) var offset = 0
    private(set) var updated: Date?
    private(set) var wordCount = 0
    private(set) var gramCount = 0
    private(set) var isLoading = false
    private(set) var isDeleting = false
    private var errorMessageKey: String?
    var errorMessage: String? { errorMessageKey.map { L10n.text($0) } }
    @ObservationIgnored private var snapshot: UUID?
    @ObservationIgnored private var loadedDataRevision: UInt64?
    @ObservationIgnored private var loadedQuery: Query?
    @ObservationIgnored private var request = UUID()
    @ObservationIgnored private var closed = false

    init(bundle: String, settings: AppLearningSettings) {
        self.bundle = bundle
        self.settings = settings
    }

    var query: Query { Query(kind: kind, search: search, ascending: ascending) }
    var isBusy: Bool { isLoading || isDeleting || settings.isClearing }
    var hasPrevious: Bool { loadedQuery == query && offset > 0 }
    var hasNext: Bool { loadedQuery == query && offset + entries.count < total }
    var deletion: Deletion? {
        guard loadedQuery == query, let snapshot, let entry = entries.first(where: { $0.id == selection }) else { return nil }
        return Deletion(snapshot: snapshot, kind: kind, entry: entry)
    }

    func searchPage() async {
        do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
        await load()
    }

    func refresh() async { await load(refresh: true) }
    func previous() async { await load(offset: max(0, offset - 100)) }
    func next() async { await load(offset: offset + 100) }

    private func load(refresh: Bool = false, offset: Int = 0) async {
        guard !closed, !Task.isCancelled else { return }
        let current = UUID()
        request = current
        let query = query
        let dataRevision = settings.dataRevision
        isLoading = true
        selection = nil
        errorMessageKey = nil
        defer { if request == current { isLoading = false } }
        var opened: UUID?
        do {
            let id: UUID
            if refresh || snapshot == nil || loadedDataRevision != dataRevision {
                id = try await settings.store.openData(bundle: bundle)
                opened = id
            } else { id = snapshot! }
            let page = try await settings.store.dataPage(id, kind: query.kind, search: query.search,
                                                          ascending: query.ascending, offset: offset)
            guard request == current, !closed, !Task.isCancelled, self.query == query,
                  settings.dataRevision == dataRevision else {
                if let opened { await settings.store.closeData(opened) }
                return
            }
            let old = snapshot
            snapshot = id
            loadedDataRevision = dataRevision
            loadedQuery = query
            entries = page.entries
            total = page.total
            self.offset = offset
            updated = page.updated
            wordCount = page.words
            gramCount = page.grams
            if opened != nil, let old { await settings.store.closeData(old) }
        } catch {
            if let opened { await settings.store.closeData(opened) }
            guard request == current, !closed, !Task.isCancelled, self.query == query else { return }
            invalidate(message: "App data could not be opened or has changed. Refresh to try again.")
        }
    }

    func delete(_ deletion: Deletion) async {
        guard !isBusy, !closed, deletion.snapshot == snapshot, deletion.kind == kind else { return }
        isDeleting = true
        request = UUID()
        defer { isDeleting = false }
        do {
            try await settings.deleteData(snapshot: deletion.snapshot, kind: deletion.kind, id: deletion.entry.id)
            await load(refresh: true)
        } catch AppLearningStore.Failure.staleSnapshot {
            invalidate(message: "App data changed. Refresh before deleting an entry.")
        } catch {
            invalidate(message: "The entry could not be deleted. Refresh to check saved data. App Learning is paused; use Retry App Learning in Settings.")
        }
    }

    func savedDataChanged() {
        guard !isDeleting, loadedDataRevision != settings.dataRevision else { return }
        invalidate(message: "App data changed. Refresh before deleting an entry.")
    }

    private func invalidate(message: String?) {
        request = UUID()
        entries = []
        selection = nil
        total = 0
        offset = 0
        updated = nil
        wordCount = 0
        gramCount = 0
        isLoading = false
        errorMessageKey = message
        releaseSnapshot()
    }

    private func releaseSnapshot() {
        let id = snapshot
        snapshot = nil
        if let id { Task { await settings.store.closeData(id) } }
    }

    func close() {
        closed = true
        invalidate(message: nil)
    }
}
