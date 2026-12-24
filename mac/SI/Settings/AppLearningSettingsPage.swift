import SwiftUI

struct AppLearningSettingsPage: View {
    @Bindable var settings: AppLearningSettings = .shared
    @State private var showsApplications = false
    @State private var clearAll = false

    var body: some View {
        SettingsGroup("App Learning") {
            Toggle("Enable App Learning", isOn: $settings.enabled)
            Text("Every 30 seconds, SI checks for recent activity and uses Accessibility to read eligible foreground windows. While SI runs, sampling can continue without a focused text field or with another input source selected. Enabled apps share a local Chinese vocabulary and word-gram model.")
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
            }
            if settings.enabled {
                DisclosureGroup("Sampling details") {
                    samplingDetails
                }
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

    private var samplingDetails: some View {
        let stats = settings.diagnostics
        return VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Last check", value: timestamp(stats.lastCheck))
            LabeledContent("Last Chinese word update", value: timestamp(stats.lastLearning))
            LabeledContent("Paragraphs in last read", value: stats.lastParagraphs?.formatted() ?? "—")
            LabeledContent("Chinese words counted in last read", value: stats.lastMatchedWords?.formatted() ?? "—")
            Divider()
            LabeledContent("Total checks", value: stats.checks.formatted())
            LabeledContent("Complete reads", value: stats.reads.formatted())
            LabeledContent("Accessibility read failures", value: stats.readFailures.formatted())
            LabeledContent("Excluded app checks", value: stats.exclusions.formatted())
            LabeledContent("New text without eligible Chinese words", value: stats.noChinese.formatted())
            Text("These statistics stay in memory and reset when you turn off App Learning, clear its data or quit SI.")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .monospacedDigit()
        .padding(.top, 6)
    }

    private func timestamp(_ date: Date?) -> String {
        date?.formatted(.dateTime.month().day().hour().minute().second().locale(L10n.locale)) ?? "—"
    }
}
