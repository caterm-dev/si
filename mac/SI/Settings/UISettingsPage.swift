import SwiftUI

struct UISettingsPage: View {
    @Bindable var settings: InterfaceLanguageSettings

    var body: some View {
        SettingsGroup("Language") {
            SettingsRow(
                title: Text("Display language"),
                detail: Text("Choose the language used by SI’s interface. Changes take effect after SI restarts.")
            ) {
                Picker("Display language", selection: $settings.language) {
                    Text("Follow System").tag(InterfaceLanguage.system)
                    Text(verbatim: "中文（简体）").tag(InterfaceLanguage.simplifiedChinese)
                    Text(verbatim: "English").tag(InterfaceLanguage.english)
                }
                .labelsHidden()
            }
            if settings.requiresRestart {
                Text("Restart SI to apply the display language.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
