import AppKit
import SwiftUI

@MainActor
final class AppLearningDataWindowController: NSWindowController, NSWindowDelegate {
    private static var windows: [String: AppLearningDataWindowController] = [:]
    private let browser: AppLearningDataBrowser
    private let applicationName: String

    static func show(bundle: String, name: String, icon: NSImage?, settings: AppLearningSettings) {
        let controller: AppLearningDataWindowController
        if let existing = windows[bundle] { controller = existing }
        else {
            controller = AppLearningDataWindowController(bundle: bundle, name: name, icon: icon, settings: settings)
            windows[bundle] = controller
        }
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    private init(bundle: String, name: String, icon: NSImage?, settings: AppLearningSettings) {
        applicationName = name
        browser = AppLearningDataBrowser(bundle: bundle, settings: settings)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 580),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = L10n.format("App Learning Data — %@", name)
        window.contentViewController = NSHostingController(rootView: AppLearningDataView(browser: browser, name: name, icon: icon))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(updateInterfaceLanguage),
                                               name: InterfaceLanguageSettings.didChange, object: InterfaceLanguageSettings.shared)
    }

    required init?(coder: NSCoder) { return nil }

    @objc private func updateInterfaceLanguage() {
        window?.title = L10n.format("App Learning Data — %@", applicationName)
    }

    func windowWillClose(_ notification: Notification) {
        browser.close()
        Self.windows[browser.bundle] = nil
    }
}
