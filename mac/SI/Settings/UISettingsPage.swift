import SwiftUI

struct UISettingsPage: View {
    @Bindable var settings: InterfaceLanguageSettings
    @Bindable var appearanceSettings: AppearanceSettings = .shared

    var body: some View {
        SettingsGroup("Language") {
            SettingsRow(
                title: Text("Display language"),
                detail: Text("Choose the language used by SI’s interface. Changes take effect immediately.")
            ) {
                Picker("Display language", selection: $settings.language) {
                    Text("Follow System").tag(InterfaceLanguage.system)
                    Text(verbatim: "中文（简体）").tag(InterfaceLanguage.simplifiedChinese)
                    Text(verbatim: "English").tag(InterfaceLanguage.english)
                }
                .labelsHidden()
            }
        }
        SettingsGroup("Theme") {
            SettingsRow(
                title: Text("Color scheme"),
                detail: Text("Choose the appearance used by Settings and the candidate window. Changes take effect immediately.")
            ) {
                Picker("Color scheme", selection: $appearanceSettings.appearance) {
                    Text("System").tag(InterfaceAppearance.system)
                    Text("Dark").tag(InterfaceAppearance.dark)
                    Text("Light").tag(InterfaceAppearance.light)
                }
                .labelsHidden()
            }
        }
        CandidateAppearanceSettings(settings: appearanceSettings)
    }
}
