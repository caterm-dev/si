import CoreGraphics
import Foundation

/// Window metadata for validating local App Learning captures; never captures images.
enum AppLearningWindow {
    /// Pin a capture to one foreground process and window, even without an input session.
    struct Target: Equatable, Sendable {
        let bundle: String
        let pid: pid_t
        let launch: Date?
        let windowID: CGWindowID

        init?(bundle: String?, pid: pid_t, launch: Date?, window: Window?) {
            guard let bundle, !bundle.isEmpty, pid > 0, pid != ProcessInfo.processInfo.processIdentifier,
                  let window, window.pid == pid, window.id != kCGNullWindowID else { return nil }
            self.bundle = bundle
            self.pid = pid
            self.launch = launch
            windowID = window.id
        }
    }

    struct Window: Equatable, Sendable {
        let id: CGWindowID
        let pid: pid_t
        let bounds: CGRect
        let level: Int
    }

    static func frontWindow(pid: pid_t) -> Window? {
        guard let records = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        return selectWindow(records: records, pid: pid)
    }

    static func selectWindow(records: [[String: Any]], pid: pid_t) -> Window? {
        var visible: [Window] = []
        for record in records {
            guard record[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  (record[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let actualLevel = record[kCGWindowLayer as String] as? Int,
                  let number = record[kCGWindowNumber as String] as? UInt32,
                  let rawBounds = record[kCGWindowBounds as String] as? [String: Any],
                  let bounds = CGRect(dictionaryRepresentation: rawBounds as CFDictionary),
                  bounds.width > 1, bounds.height > 1 else { continue }
            visible.append(Window(id: number, pid: pid, bounds: bounds, level: actualLevel))
        }
        return visible.first(where: { $0.level == 0 }) ?? visible.first
    }
}
