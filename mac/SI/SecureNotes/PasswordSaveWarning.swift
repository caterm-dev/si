import AppKit

/// Keep the host focused and never put the generated value in an error message.
@MainActor
enum PasswordSaveWarning {
    private static var dismissal: Task<Void, Never>?

    static func show() {
        guard let screen = NSScreen.main else { return }
        dismissal?.cancel()
        let message = L10n.text("Password inserted but not saved. Check Secure Notes.")
        let label = NSTextField(wrappingLabelWithString: message)
        let width = min(340, screen.visibleFrame.width - 64)
        let size = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: 200)) ?? label.fittingSize
        label.frame = NSRect(x: 16, y: 12, width: width, height: ceil(size.height))
        let frame = NSRect(x: screen.visibleFrame.midX - width / 2 - 16, y: screen.visibleFrame.minY + 48,
                           width: width + 32, height: label.frame.height + 24)
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.transient, .fullScreenAuxiliary, .canJoinAllSpaces]
        panel.contentView?.addSubview(label)
        panel.orderFrontRegardless()
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        dismissal = Task {
            try? await Task.sleep(for: .seconds(7))
            panel.close()
        }
    }
}
