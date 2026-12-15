import Foundation
import Testing
@testable import SISettings

struct AppLearningActivityGateTests {
    @Test func checksRunEveryThirtySeconds() {
        #expect(AppLearningActivityGate.pollInterval == .seconds(30))
    }

    @Test(arguments: [0.0, 0.1, 15, 29.999, 30])
    func activityWithinTheLastThirtySecondsSamples(idleSeconds: Double) {
        #expect(AppLearningActivityGate.shouldSample(idleSeconds: idleSeconds))
    }

    @Test(arguments: [30.001, 45, 60, Double.greatestFiniteMagnitude])
    func olderActivityDoesNotSampleEvenAfterADelayedCheck(idleSeconds: Double) {
        #expect(!AppLearningActivityGate.shouldSample(idleSeconds: idleSeconds))
    }

    @Test func activityBetweenChecksIsEligibleWithoutAnotherAction() {
        // One action at second 10 is still eligible at the scheduled second-30 check.
        #expect(AppLearningActivityGate.shouldSample(idleSeconds: 20))
        // With no further action, the second-60 check skips sampling.
        #expect(!AppLearningActivityGate.shouldSample(idleSeconds: 50))
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity, -1])
    func invalidOrUnavailableIdleTimeFailsClosed(idleSeconds: Double) {
        #expect(!AppLearningActivityGate.shouldSample(idleSeconds: idleSeconds))
    }
}
