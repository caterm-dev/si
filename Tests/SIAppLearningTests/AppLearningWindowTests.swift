import CoreGraphics
import Foundation
import Testing
@testable import SIAppLearning

struct AppLearningWindowTests {
    @Test func selectsTheInputAppsFrontNormalWindow() throws {
        func record(_ id: Int, pid: Int, layer: Int = 0) -> [String: Any] {
            [kCGWindowNumber as String: NSNumber(value: id), kCGWindowOwnerPID as String: NSNumber(value: pid),
             kCGWindowLayer as String: layer, kCGWindowAlpha as String: 1.0,
             kCGWindowBounds as String: CGRect(x: 10, y: 20, width: 500, height: 400).dictionaryRepresentation]
        }
        let records = [record(1, pid: 100, layer: 3), record(2, pid: 200), record(3, pid: 100), record(4, pid: 100)]
        let window = try #require(AppLearningWindow.selectWindow(records: records, pid: 100))
        #expect(window.id == 3)
        #expect(window.pid == 100)
        #expect(AppLearningWindow.selectWindow(records: [records[0]], pid: 100)?.id == 1)
        #expect(AppLearningWindow.selectWindow(records: records, pid: 300) == nil)
    }
}
