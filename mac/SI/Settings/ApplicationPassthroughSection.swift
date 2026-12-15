import SwiftUI

struct ApplicationPassthroughSection: View {
    @Bindable var settings: LanguageSettings
    @State private var permissions = ExperimentPermissions.shared
    @State private var showsApplications = false
    @State private var recordsShortcut = false
    @State private var clearsInputAreas = false

    var body: some View {
        SettingsGroup("English Mode") {
            Text("Type English directly without candidates or automatic conversion.")
                .font(.callout).foregroundStyle(.secondary)
            SettingsRow(title: Text("English Mode Shortcut"), detail: Text(settings.directInputShortcut.displayName)) {
                HStack {
                    Button("Record Shortcut…") { recordsShortcut = true }
                    Button("Reset Shortcut") { settings.directInputShortcut = .default }
                        .disabled(settings.directInputShortcut == .default)
                }
            }
            if settings.directInputShortcut.singleModifier != nil {
                Text("Tap and release the modifier key on its own. Long holds, key combinations and mouse actions do not switch modes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text(L10n.text(settings.rememberControlInput
                 ? "While SI is selected, the shortcut toggles English mode for the focused input area. If the app is set to English mode, the shortcut also turns off that application rule."
                 : "While SI is selected, the shortcut toggles English mode for the current app and saves the choice for the entire app."))
                .font(.callout).foregroundStyle(.secondary)
            Divider()
            SettingsRow(title: Text("Automatically Remember English Mode"),
                detail: Text("Remember your English mode choice for each input area and restore it when you return. Requires Accessibility permission.")) {
                Toggle("Automatically Remember English Mode", isOn: $settings.rememberControlInput).labelsHidden()
            }
            if settings.rememberControlInput && !permissions.accessibilityGranted {
                SettingsRow(title: Text("Accessibility"), detail: Text("Allow Accessibility to remember input areas. SI does not request permission while typing.")) {
                    Button("Open Accessibility Settings…", action: permissions.openAccessibilitySettings)
                }
            }
            SettingsRow(title: Text(L10n.format("Remembered input areas: %ld", settings.controlInputKeys.count))) {
                Button("Clear Remembered Input Areas…", role: .destructive) { clearsInputAreas = true }
                    .disabled(settings.controlInputKeys.isEmpty)
            }
            DisclosureGroup("About Automatic Memory") {
                Text("SI identifies input areas using application and control metadata, without reading their contents. Areas without a usable identity are remembered only while focused. Application-wide rules take priority.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Up to 1,000 input areas are remembered on this Mac; the oldest saved choice is replaced at capacity. Turning this switch off keeps saved choices and restores the application-wide shortcut.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            SettingsRow(
                title: Text("English Mode by Application"),
                detail: Text(L10n.format("Applications using English mode: %ld", settings.passthroughApplications.count))
            ) {
                Button("Configure Applications…") { showsApplications = true }
            }
            Text("Use English mode throughout selected apps, including every browser tab or editor pane. Application rules take priority over automatically remembered choices.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .task { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
        .confirmationDialog("Clear Remembered Input Areas?", isPresented: $clearsInputAreas) {
            Button("Clear", role: .destructive, action: settings.clearControlInput)
        } message: {
            Text("This removes all remembered input-area choices. Application-wide English Mode rules are kept.")
        }
        .sheet(isPresented: $recordsShortcut) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Record English Mode Shortcut").font(.headline)
                Text("Tap Control, Option, Command or Shift, or press a letter, number or punctuation key with Control, Option or Command. Escape cancels.")
                DirectInputShortcutRecorder(onRecord: { shortcut in
                    settings.directInputShortcut = shortcut
                    recordsShortcut = false
                }, onCancel: { recordsShortcut = false })
                    .frame(height: 1)
                Button("Cancel", role: .cancel) { recordsShortcut = false }
            }
            .padding(24)
            .frame(width: 440)
        }
        .sheet(isPresented: $showsApplications) { ApplicationPassthroughView(settings: settings) }
    }
}
