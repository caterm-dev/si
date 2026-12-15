import Foundation
import CSIRust

/// The storage actor exclusively owns this reader and copies every borrowed UTF-8 slice before
/// releasing a page. Browsing requires neither a conversion engine nor learning consent.
public final class RustAppLearningData {
    public enum Failure: Error { case storage, stale }
    private let handle: OpaquePointer

    public init?(directory: URL, bundle: String) {
        guard let handle = directory.withUnsafeFileSystemRepresentation({ path in
            bundle.withCString { si_app_data_open(path, $0) }
        }) else { return nil }
        self.handle = handle
    }

    deinit { si_app_data_close(handle) }

    public func page(kind: AppLearningDataKind, search: String, ascending: Bool, offset: Int) throws -> AppLearningDataPage {
        guard offset >= 0, let page = Array(search.utf8).withUnsafeBufferPointer({
            si_app_data_page(handle, kind.rawValue, $0.baseAddress, $0.count, ascending, offset, 100)
        }) else { throw Failure.storage }
        defer { si_app_data_page_free(page) }
        var summary = SIAppDataSummary()
        guard si_app_data_summary(handle, &summary) else { throw Failure.storage }
        var entries: [AppLearningDataEntry] = []
        var entry = SIAppDataEntryView()
        while si_app_data_page_entry(page, entries.count, &entry) {
            var words: [UserLexiconEntry] = []
            for token in 0..<entry.word_count {
                var word = SIUserEntryView()
                guard si_app_data_page_word(page, entries.count, token, &word) else { throw Failure.storage }
                let text = String(decoding: UnsafeBufferPointer(start: word.text, count: word.text_bytes), as: UTF8.self)
                let reading = String(decoding: UnsafeBufferPointer(start: word.reading, count: word.reading_bytes), as: UTF8.self)
                words.append(UserLexiconEntry(text: text, reading: reading, index: word.index, count: word.count))
            }
            entries.append(AppLearningDataEntry(id: entry.id, words: words, count: entry.count))
        }
        return AppLearningDataPage(entries: entries, total: si_app_data_page_total(page), revision: summary.revision,
                                   updated: Date(timeIntervalSince1970: TimeInterval(summary.updated)),
                                   words: summary.words, grams: summary.grams)
    }

    public func delete(kind: AppLearningDataKind, id: Int, session: RustAppLearning?) throws {
        guard id >= 0 else { throw Failure.storage }
        switch si_app_data_delete(handle, session?.handle, kind.rawValue, id) {
        case 1: return
        case 0: throw Failure.stale
        default: throw Failure.storage
        }
    }
}
