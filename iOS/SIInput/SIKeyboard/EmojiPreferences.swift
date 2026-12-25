import Foundation

/// Private to the extension. Serialize snapshots so a clear always wins over older taps.
@MainActor
final class EmojiPreferences {
    static let shared = EmojiPreferences()
    private static let key = "emoji.usage.v1"
    private var writer: Task<Void, Never>?
    private(set) var usage: EmojiUsage?

    private init() {
        let key = Self.key
        Task {
            usage = await Task.detached {
                let data = UserDefaults.standard.data(forKey: key)
                return data.flatMap { try? JSONDecoder().decode(EmojiUsage.self, from: $0) } ?? EmojiUsage()
            }.value
        }
    }

    func save(_ value: EmojiUsage) {
        usage = value
        let key = Self.key
        writer = Task.detached { [writer] in
            await writer?.value
            UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
        }
    }
}
