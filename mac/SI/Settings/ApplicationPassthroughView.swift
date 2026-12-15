import SwiftUI

struct ApplicationPassthroughView: View {
    let settings: LanguageSettings

    var body: some View {
        ApplicationManagementView(
            title: "English Mode by Application",
            description: "Turn on English mode for apps where you want keys to pass through unchanged. This applies to the entire app, including every browser tab or editor pane.",
            symbol: "keyboard",
            toggleTitle: "English Mode",
            retainedApplications: settings.passthroughApplications,
            isEnabled: { settings.usesPassthrough(in: $0) },
            setEnabled: { settings.setPassthrough($0, for: $1) },
            accessibilityLabel: { L10n.format("English mode for %@, %@", $0.name, $0.id) })
    }
}
