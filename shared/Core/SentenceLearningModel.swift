import Foundation

/// A read-only conversion snapshot with global user and optional current-app evidence.
public final class SentenceLearningModel: Sendable {
    let conversion: RustConversion

    init(conversion: RustConversion) {
        self.conversion = conversion
    }

    /// Background storage access only. The resulting decoder shares immutable base/user
    /// resources and the selected neural model; it owns the locked app snapshot.
    public static func loadApp(at directory: URL, bundle: String, userModel: SentenceLearningModel?) throws -> SentenceLearningModel? {
        guard let base = userModel?.conversion ?? RustConversion.shared else { throw SentenceLearningStore.StoreError.profile }
        return try base.loadAppModel(at: directory, bundle: bundle).map(SentenceLearningModel.init(conversion:))
    }
}
