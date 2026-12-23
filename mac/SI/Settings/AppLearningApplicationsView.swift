import SwiftUI

struct AppLearningApplicationsView: View {
    let settings: AppLearningSettings

    var body: some View {
        ApplicationManagementView(
            title: "Manage Applications",
            description: "All apps are enabled by default. Turning off an app stops sampling and use of the shared model in that app. Previously learned words remain available in other enabled apps.",
            symbol: "app.connected.to.app.below.fill",
            toggleTitle: "App Learning",
            retainedApplications: settings.disabledApplications,
            isEnabled: { settings.isEnabled(in: $0) },
            setEnabled: { settings.setEnabled($0, for: $1) },
            accessibilityLabel: { L10n.format("App Learning for %@, %@", $0.name, $0.id) })
    }
}
