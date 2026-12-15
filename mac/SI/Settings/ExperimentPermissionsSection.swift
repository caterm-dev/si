import SwiftUI

struct ExperimentPermissionsSection: View {
    var permissions: ExperimentPermissions = .shared

    var body: some View {
        SettingsGroup("System Access") {
            SettingsRow(
                title: Text("Accessibility"),
                detail: Text(L10n.text(permissions.accessibilityGranted ? "Allowed" : "Not allowed"))
            ) {
                Button("Open Settings…", action: permissions.openAccessibilitySettings)
                    .accessibilityLabel("Open Accessibility Settings…")
            }
            Divider()
            Button("Refresh Permission Status") { permissions.refresh() }
        }
        SettingsGroup("Granting Permissions") {
            Text("To grant Accessibility permission, drag SI from the floating panel into the list in System Settings.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .task {
            await refreshPermissionStatus()
        }
    }

    private func refreshPermissionStatus() async {
        while !Task.isCancelled {
            permissions.refresh()
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
        }
    }
}
