import SwiftUI

struct ApplicationPassthroughSection: View {
    @Bindable var settings: LanguageSettings
    @State private var permissions = ExperimentPermissions.shared
    @State private var showsApplications = false
    @State private var recordsShortcut = false
    @State private var clearsInputAreas = false

    var body: some View {
        VStack(spacing: 20) {
            SettingsGroup("Input Areas") {
                SettingsRow(title: Text("Remember Direct Input by Input Area"),
                    detail: Text("Remember your shortcut choice for each input area and restore it when you return. Requires Accessibility permission.")) {
                    Toggle("Remember Direct Input by Input Area", isOn: $settings.rememberControlInput).labelsHidden()
                }
                Text("SI identifies input areas using application and control metadata, without reading their contents. Areas without a usable identity are remembered only while focused. Application-wide rules take priority.")
                    .font(.callout).foregroundStyle(.secondary)
                if settings.rememberControlInput && !permissions.accessibilityGranted {
                    SettingsRow(title: Text("Accessibility"), detail: Text("Allow Accessibility to remember input areas. SI does not request permission while typing.")) {
                        Button("Open Accessibility Settings…", action: permissions.openAccessibilitySettings)
                    }
                }
                Divider()
                SettingsRow(title: Text(L10n.format("Remembered input areas: %ld", settings.controlInputKeys.count))) {
                    Button("Clear Remembered Input Areas…", role: .destructive) { clearsInputAreas = true }
                        .disabled(settings.controlInputKeys.isEmpty)
                }
                Text("Up to 1,000 input areas are remembered on this Mac; the oldest saved choice is replaced at capacity. Turning this switch off keeps saved choices and restores the application-wide shortcut.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            SettingsGroup("Applications") {
                SettingsRow(
                    title: Text("Direct Input"),
                    detail: Text(L10n.format("Applications using direct input: %ld", settings.passthroughApplications.count))
                ) {
                    Button("Manage Direct Input…") { showsApplications = true }
                }
                Divider()
                SettingsRow(title: Text("Toggle Direct Input Shortcut"), detail: Text(settings.directInputShortcut.displayName)) {
                    HStack {
                        Button("Record Shortcut…") { recordsShortcut = true }
                        Button("Reset Shortcut") { settings.directInputShortcut = .default }
                            .disabled(settings.directInputShortcut == .default)
                    }
                }
                Text(L10n.text(settings.rememberControlInput
                     ? "While SI is selected, the shortcut toggles Direct Input for the focused input area. For apps forced to Direct Input, change the application rule first."
                     : "While SI is selected, toggle direct input for the current app. The rule is saved for the entire app."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Divider()
                Text("Pass keys directly to selected apps, such as Terminal, without candidates or automatic conversion. Application rules apply to every input area and take priority over remembered choices.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .task { permissions.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in permissions.refresh() }
        .confirmationDialog("Clear Remembered Input Areas?", isPresented: $clearsInputAreas) {
            Button("Clear", role: .destructive, action: settings.clearControlInput)
        } message: {
            Text("This removes all remembered input-area choices. Application-wide Direct Input rules are kept.")
        }
        .sheet(isPresented: $recordsShortcut) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Record Direct Input Shortcut").font(.headline)
                Text("Press a letter, number or punctuation key with Control, Option or Command. Escape cancels.")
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
