import AppKit
import SwiftUI

struct AppLearningProfileRow: View {
    let bundle: String
    let words: Int
    let grams: Int
    let isClearing: Bool
    let settings: AppLearningSettings
    let delete: () -> Void
    @State private var application: InstalledApplication?
    @State private var icon: NSImage?
    @ScaledMetric private var iconSize = 32

    private var name: String { application?.name ?? L10n.text("Unavailable Application") }

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: "app").resizable().scaledToFit().foregroundStyle(.secondary)
                }
            }
            .frame(width: iconSize, height: iconSize)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(name)
                Text(L10n.format("%ld words · %ld word grams", words, grams))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("View Data…", action: showData).disabled(isClearing)
                .accessibilityLabel(L10n.format("View App Learning data for %@", name))
            Button("Delete", role: .destructive, action: delete)
                .accessibilityLabel(L10n.format("Delete App Learning for %@", name))
                .disabled(isClearing)
        }
        .padding(.vertical, 4)
        .task(id: bundle) { await loadApplication() }
    }

    private func loadApplication() async {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        let resolved = await ApplicationDiscovery.shared.application(at: url)
        guard !Task.isCancelled else { return }
        application = resolved
        icon = NSWorkspace.shared.icon(forFile: url.path)
    }

    private func showData() {
        AppLearningDataWindowController.show(bundle: bundle, name: name, icon: icon, settings: settings)
    }
}
