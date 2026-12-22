import SwiftUI
import SICore

@MainActor
@Observable
final class KeyboardSettings {
    var profile = KeyboardProfile() {
        didSet {
            guard ready, profile != oldValue else { return }
            save()
        }
    }
    private(set) var ready = false
    private(set) var error: String?
    private var revision = 0

    func load() async {
        guard !ready else { return }
        do {
            profile = try await KeyboardProfileStore.shared.read(createIfMissing: true)
            error = nil
            ready = true
        } catch {
            self.error = "Unable to read shared settings. Check the App Group and try again."
        }
    }

    func save() {
        revision += 1
        Task { [profile, revision] in
            do {
                try await KeyboardProfileStore.shared.write(profile, revision: revision)
                if self.revision == revision { error = nil }
            } catch {
                if self.revision == revision { self.error = "Settings could not be saved. Try again." }
            }
        }
    }
}
