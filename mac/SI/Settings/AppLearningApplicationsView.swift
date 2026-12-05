import SwiftUI

struct AppLearningApplicationsView: View {
    let settings: AppLearningSettings

    var body: some View {
        ApplicationManagementView(
            title: "Manage Applications",
            description: "When App Learning is enabled, all apps are on by default. Turn off individual apps to stop sampling and use of their saved models. Saved data is kept.",
            symbol: "app.connected.to.app.below.fill",
            toggleTitle: "App Learning",
            retainedApplications: settings.disabledApplications.union(settings.profiles.map(\.bundle)),
            isEnabled: { settings.isEnabled(in: $0) },
            setEnabled: { settings.setEnabled($0, for: $1) },
            accessibilityLabel: { L10n.format("App Learning for %@, %@", $0.name, $0.id) })
    }
}
