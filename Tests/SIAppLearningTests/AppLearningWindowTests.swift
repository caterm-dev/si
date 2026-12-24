import CoreGraphics
import Foundation
import Testing
@testable import SIAppLearning

struct AppLearningWindowTests {
    @Test func foregroundIdentityNeedsNoInputClientAndRejectsChangedTargets() throws {
        let pid = ProcessInfo.processInfo.processIdentifier + 1
        func target(_ bundle: String? = "org.example.reader", owner: pid_t? = nil, launch: TimeInterval = 1,
                    window: CGWindowID = 10) -> AppLearningWindow.Target? {
            let owner = owner ?? pid
            return AppLearningWindow.Target(bundle: bundle, pid: owner, launch: Date(timeIntervalSince1970: launch),
                window: .init(id: window, pid: owner, bounds: .zero, level: 0))
        }
        let original = try #require(target())
        #expect(target() == original)
        #expect(target(nil) == nil)
        #expect(target("") == nil)
        #expect(target(owner: ProcessInfo.processInfo.processIdentifier) == nil)
        #expect(target(window: kCGNullWindowID) == nil)
        #expect(target("org.example.other") != original)
        #expect(target(owner: pid + 1) != original)
        #expect(target(launch: 2) != original)
        #expect(target(window: 11) != original)
        #expect(AppLearningWindow.Target(bundle: original.bundle, pid: pid, launch: nil, window: nil) == nil)
        #expect(AppLearningWindow.Target(bundle: original.bundle, pid: pid, launch: nil,
            window: .init(id: 10, pid: pid + 1, bounds: .zero, level: 0)) == nil)
    }

    @Test func selectsTheForegroundAppsFrontNormalWindow() throws {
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
