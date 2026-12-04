import Foundation
import Testing
@testable import SIAppLearning

@MainActor
struct AppLearningCaptureTests {
    @Test(arguments: [true, false])
    func ownProcessIsRejectedBeforeValidationOrAXReads(validationResult: Bool) async throws {
        var validations = 0
        let capture = AppLearningCapture(pid: ProcessInfo.processInfo.processIdentifier) {
            validations += 1
            return validationResult
        }
        do {
            _ = try await capture.capture()
            Issue.record("App Learning must never read its own process")
        } catch AppLearningCapture.Failure.unavailable {}
        #expect(validations == 0)
    }
}
