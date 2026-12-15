import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ApplicationManagementRow: View {
    let application: InstalledApplication
    let accessibilityLabel: String
    @Binding var isEnabled: Bool
    @State private var icon: NSImage?
    @ScaledMetric private var iconSize = 36

    private var isUnavailable: Bool { application.bundleURL == nil && application.name == application.id }

    var body: some View {
        Toggle(isOn: $isEnabled) {
            HStack(spacing: 12) {
                Group {
                    if let icon {
                        Image(nsImage: icon).resizable().scaledToFit()
                    } else {
                        Image(systemName: "app.dashed").resizable().scaledToFit().foregroundStyle(.secondary)
                    }
                }
                .frame(width: iconSize, height: iconSize)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isUnavailable ? L10n.text("Unavailable Application") : application.name)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                    if isUnavailable {
                        Text(application.id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .accessibilityLabel(accessibilityLabel)
        .help(application.id)
        .padding(.vertical, 7)
        .task(id: application.bundleURL) { loadIcon() }
    }

    private func loadIcon() {
        icon = application.bundleURL.map { NSWorkspace.shared.icon(forFile: $0.path) }
            ?? NSWorkspace.shared.icon(for: .applicationBundle)
    }
}
