import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Shared application discovery and presentation. Callers own each feature's rule semantics.
struct ApplicationManagementView: View {
    let title: LocalizedStringKey
    let description: LocalizedStringKey
    let symbol: String
    let toggleTitle: LocalizedStringKey
    let retainedApplications: Set<String>
    let isEnabled: (String) -> Bool
    let setEnabled: (Bool, String) -> Void
    let accessibilityLabel: (InstalledApplication) -> String
    @Environment(\.dismiss) private var dismiss
    @State private var applications: [InstalledApplication] = []
    @State private var addedApplications: [InstalledApplication] = []
    @State private var search = ""
    @State private var filter: ApplicationListFilter = .all
    @State private var isLoading = true
    @State private var refreshGeneration = 0
    @State private var errorMessage: String?

    private func binding(for application: InstalledApplication) -> Binding<Bool> {
        Binding(get: { isEnabled(application.id) }, set: { setEnabled($0, application.id) })
    }

    var body: some View {
        let catalog = ApplicationList(discovered: addedApplications + applications, retaining: retainedApplications)
        let visible = catalog.matching(search, filter: filter, isEnabled: isEnabled)
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 48, height: 48)
                    .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    Text(description).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(24)
            VStack(spacing: 14) {
                HStack(spacing: 16) {
                    ApplicationSearchField(text: $search)
                    Picker("Show applications", selection: $filter) {
                        ForEach(ApplicationListFilter.allCases) { option in
                            Text(L10n.text(option.title)).tag(option)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .fixedSize()
                }
                VStack(spacing: 0) {
                    HStack {
                        Text("Application")
                        Spacer()
                        Text(toggleTitle)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    Divider()
                    List(visible) { application in
                        ApplicationManagementRow(application: application,
                                                 accessibilityLabel: accessibilityLabel(application),
                                                 isEnabled: binding(for: application))
                            .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .overlay {
                        if isLoading && applications.isEmpty && addedApplications.isEmpty {
                            ProgressView("Finding applications…")
                        } else if visible.isEmpty {
                            ContentUnavailableView("No Matching Applications", systemImage: "app.dashed",
                                                   description: Text("Try another search or change the filter."))
                        }
                    }
                }
                .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 12))
                .clipShape(.rect(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
                HStack(spacing: 8) {
                    Text(L10n.format("%ld applications · %ld enabled", catalog.applications.count,
                                     catalog.applications.filter { isEnabled($0.id) }.count))
                    Spacer()
                    if isLoading { ProgressView().controlSize(.small).accessibilityLabel("Finding applications…") }
                    Button("Refresh", systemImage: "arrow.clockwise") { refreshGeneration &+= 1 }
                        .buttonStyle(.borderless)
                        .disabled(isLoading)
                }
                .font(.caption).foregroundStyle(.secondary)
                if let errorMessage { Text(L10n.text(errorMessage)).font(.callout).foregroundStyle(.red) }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20)
            Divider()
            HStack {
                Button("Add Application…", systemImage: "plus", action: addApplication)
                    .disabled(isLoading)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 660, idealWidth: 700, minHeight: 540, idealHeight: 620)
        .task(id: refreshGeneration) { await loadApplications() }
        .onExitCommand {
            if search.isEmpty { dismiss() }
            else { search = "" }
        }
    }

    private func loadApplications() async {
        isLoading = true
        let runningURLs = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }.compactMap(\.bundleURL)
        let found = await ApplicationDiscovery.shared.applications(including: runningURLs)
        guard !Task.isCancelled else { return }
        applications = found
        isLoading = false
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.title = L10n.text("Add Application")
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                guard let application = await ApplicationDiscovery.shared.application(at: url) else {
                    errorMessage = "This application does not provide a bundle identifier."
                    return
                }
                addedApplications.removeAll { $0.id == application.id }
                addedApplications.append(application)
                search = ""
                filter = .all
                errorMessage = nil
            }
        }
    }
}
