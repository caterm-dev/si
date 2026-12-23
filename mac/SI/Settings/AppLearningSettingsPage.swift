import SwiftUI

struct AppLearningSettingsPage: View {
    @Bindable var settings: AppLearningSettings = .shared
    @State private var showsApplications = false
    @State private var clearAll = false

    var body: some View {
        SettingsGroup("App Learning") {
            Toggle("Enable App Learning", isOn: $settings.enabled)
            Text("Every 30 seconds, SI checks for recent activity and uses Accessibility to sample eligible foreground text, excluding buttons. All enabled apps share one local vocabulary and word-gram model for conversion and ranking.")
                .font(.callout)
                .foregroundStyle(.secondary)
            if settings.enabled && !settings.permissionGranted {
                Text("Allow SI in macOS Accessibility settings, then refresh permission status here. No app text is read until permission is granted.")
                    .font(.callout)
                HStack {
                    Button("Open Accessibility Settings…") { ExperimentPermissions.shared.openAccessibilitySettings() }
                    Button("Refresh Permission Status") { settings.refreshPermission() }
                }
            }
            if let error = settings.errorMessage {
                Text(error).foregroundStyle(.red)
                Button("Retry App Learning") { settings.retry() }
            } else if settings.enabled && settings.permissionGranted {
                Text(settings.status).font(.callout).foregroundStyle(.secondary)
                if settings.isSampling { ProgressView().controlSize(.small).accessibilityLabel("Reading app text") }
                if let date = settings.lastSample { Text(date, style: .time).font(.caption).foregroundStyle(.secondary) }
            }
        }
        SettingsGroup("Applications") {
            Text("All apps are enabled by default. Turning off an app stops sampling and use of the shared model in that app. Previously learned words remain available in other enabled apps.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Manage Applications…") { showsApplications = true }
        }
        .sheet(isPresented: $showsApplications) { AppLearningApplicationsView(settings: settings) }
        SettingsGroup("Saved App Data") {
            Text("All apps share a total storage limit of 64 MiB. Only derived words, word grams and metadata are saved on this Mac. Turning off App Learning keeps the data.")
                .font(.callout).foregroundStyle(.secondary)
            if let profile = settings.profile {
                AppLearningProfileRow(words: profile.words, grams: profile.grams, settings: settings)
            }
            Button("Clear All App Learning Data…", role: .destructive) { clearAll = true }
                .disabled(settings.isClearing)
        }
        .confirmationDialog("Clear all App Learning data?", isPresented: $clearAll) {
            Button("Delete All", role: .destructive) { Task { await settings.clear() } }
        } message: {
            Text("This deletes app vocabulary, word grams and metadata. Other personal data is kept.")
        }
        .task {
            await settings.load()
            while !Task.isCancelled {
                settings.refreshPermission()
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            }
        }
    }
}
