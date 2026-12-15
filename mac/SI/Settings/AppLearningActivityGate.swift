import Foundation

/// Activity timing only. No input events, key identities or pointer positions are retained.
enum AppLearningActivityGate {
    static let pollInterval: Duration = .seconds(30)

    /// Each scheduled check considers only activity within the preceding 30 seconds.
    static func shouldSample(idleSeconds: Double) -> Bool {
        idleSeconds.isFinite && idleSeconds >= 0 && idleSeconds <= 30
    }
}
