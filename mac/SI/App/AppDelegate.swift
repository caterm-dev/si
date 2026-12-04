import SwiftUI
import InputMethodKit
import OSLog

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let updater = AppUpdater()
    private var server: IMKServer?
    private var settingsWindow: NSWindow?
    private var initialSettingsScreen: NSScreen?
    private let logger = Logger(subsystem: "com.caterm.si", category: "Lifecycle")

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppearanceSettings.shared.apply()
        NotificationCenter.default.addObserver(self, selector: #selector(updateInterfaceLanguage),
                                               name: InterfaceLanguageSettings.didChange, object: InterfaceLanguageSettings.shared)
        if RustConversion.shared == nil {
            logger.error("Unable to load the Rust conversion resources.")
        }
        guard let identifier = Bundle.main.bundleIdentifier,
              let connection = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String,
              let server = IMKServer(name: connection, bundleIdentifier: identifier) else {
            logger.fault("Unable to initialize the SI input method server.")
            NSApplication.shared.terminate(nil)
            return
        }
        self.server = server
        LanguageSettings.shared.prepareRankingModel()
        updater.start()
        AppLearningSampler.shared.start()
        ControlInputFocus.shared.start()
        Task {
            async let appMemory: Void = ApplicationMemorySettings.shared.start()
            async let history: Void = InputHistorySettings.shared.start()
            async let sentences: Void = SentenceLearningSettings.shared.start()
            _ = await (appMemory, history, sentences)
        }
        if ProcessInfo.processInfo.arguments.contains("--settings") {
            showSettings()
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        #if DEBUG
        AXDataExport.shared.cancel()
        #endif
        Task {
            await ControlInputFocus.shared.stop()
            await AppLearningSampler.shared.shutdown()
            async let appMemory: Void = ApplicationMemorySettings.shared.flush()
            async let history: Void = InputHistorySettings.shared.flush()
            async let sentences: Void = SentenceLearningSettings.shared.flush()
            _ = await (appMemory, history, sentences)
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc private func updateInterfaceLanguage() {
        settingsWindow?.title = L10n.text("SI Settings")
    }

    func windowDidResize(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        centerSettingsWindowIfReady(window)
    }

    private func centerSettingsWindowIfReady(_ window: NSWindow) {
        guard window === settingsWindow, let screen = initialSettingsScreen,
              !window.contentLayoutRect.isEmpty else { return }
        // Hosting initially has no content height. Position once, after its normal first resize.
        initialSettingsScreen = nil
        let area = screen.visibleFrame
        let frame = window.frame
        window.setFrameOrigin(NSPoint(
            x: area.midX - frame.width / 2,
            y: area.midY - frame.height / 2
        ))
    }

    func showSettings() {
        NSApplication.shared.setActivationPolicy(.accessory)
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 920, height: 650),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered, defer: false
            )
            window.title = L10n.text("SI Settings")
            window.contentViewController = NSHostingController(rootView: SettingsView(settings: .shared, updater: updater))
            window.isReleasedWhenClosed = false
            settingsWindow = window
            initialSettingsScreen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
                ?? NSScreen.main
            window.delegate = self
        }
        if let window = settingsWindow {
            window.makeKeyAndOrderFront(nil)
            centerSettingsWindowIfReady(window)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}
