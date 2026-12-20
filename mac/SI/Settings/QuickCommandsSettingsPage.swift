import SwiftUI
#if SWIFT_PACKAGE
import SICore
#endif

struct QuickCommandsSettingsPage: View {
    @Bindable var settings: LanguageSettings

    var body: some View {
        SettingsGroup("Quick Commands") {
            SettingsRow(title: Text("Enable quick commands"),
                        detail: Text("An exact command appears first. With it highlighted, press Tab to preview the result on a second row. Press Tab again or click the result to insert. Escape dismisses the preview.")) {
                Toggle("Enable quick commands", isOn: $settings.quickCommands.enabled).labelsHidden()
            }
            Group {
                Divider()
                SettingsRow(title: Text("uuid"), detail: Text("Generate a UUID.")) {
                    Toggle("uuid", isOn: $settings.quickCommands.uuidEnabled).labelsHidden()
                }
                Divider()
                SettingsRow(title: Text("date"), detail: Text("Insert the local date, optionally with the time.")) {
                    Toggle("date", isOn: $settings.quickCommands.dateEnabled).labelsHidden()
                }
                Picker("Date format", selection: $settings.quickCommands.dateFormat) {
                    ForEach(QuickCommandDateFormat.allCases, id: \.self) { format in
                        Text(verbatim: format.rawValue).tag(format)
                    }
                }
                Divider()
                SettingsRow(title: Text("time"), detail: Text("Insert the current local time (HH:mm:ss).")) {
                    Toggle("time", isOn: $settings.quickCommands.timeEnabled).labelsHidden()
                }
                Divider()
                SettingsRow(title: Text("pwd"), detail: Text("Generate a random password locally. SI saves it with the app name only if you have set a master password for Secure Notes.")) {
                    Toggle("pwd", isOn: $settings.quickCommands.passwordEnabled).labelsHidden()
                }
                VStack(alignment: .leading, spacing: 12) {
                    Stepper(value: $settings.quickCommands.passwordLength, in: 8...64) {
                        Text(L10n.format("Password length: %ld", settings.quickCommands.passwordLength))
                    }
                    Picker("Password letters", selection: $settings.quickCommands.passwordLetterCase) {
                        Text("Uppercase and lowercase").tag(QuickCommandLetterCase.mixed)
                        Text("Lowercase only").tag(QuickCommandLetterCase.lowercase)
                        Text("Uppercase only").tag(QuickCommandLetterCase.uppercase)
                    }
                    Toggle("Include digits", isOn: $settings.quickCommands.passwordIncludesDigits)
                    Toggle("Include special symbols", isOn: $settings.quickCommands.passwordIncludesSymbols)
                    Text("The first character is always a letter. Each enabled character type appears at least once.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    if settings.quickCommands.passwordIncludesSymbols {
                        Text(verbatim: "!@#$%^&*_-+=")
                            .font(.system(.callout, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
                .disabled(!settings.quickCommands.passwordEnabled)
            }
            .disabled(!settings.quickCommands.enabled)
        }
    }
}
