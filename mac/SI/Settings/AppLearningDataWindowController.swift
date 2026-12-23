import AppKit
import SwiftUI

@MainActor
final class AppLearningDataWindowController: NSWindowController, NSWindowDelegate {
    private static var shared: AppLearningDataWindowController?
    private let browser: AppLearningDataBrowser

    static func show(settings: AppLearningSettings) {
        let controller = shared ?? AppLearningDataWindowController(settings: settings)
        shared = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private init(settings: AppLearningSettings) {
        browser = AppLearningDataBrowser(settings: settings)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = L10n.text("Shared App Learning Data")
        window.contentViewController = NSHostingController(rootView: AppLearningDataView(browser: browser))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(updateInterfaceLanguage),
                                               name: InterfaceLanguageSettings.didChange, object: InterfaceLanguageSettings.shared)
    }

    required init?(coder: NSCoder) { return nil }

    @objc private func updateInterfaceLanguage() {
        window?.title = L10n.text("Shared App Learning Data")
    }

    func windowWillClose(_ notification: Notification) {
        browser.close()
        Self.shared = nil
    }
}
