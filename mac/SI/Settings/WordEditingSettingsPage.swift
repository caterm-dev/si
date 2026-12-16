import SwiftUI

struct WordEditingSettingsPage: View {
    @Bindable var settings: LanguageSettings

    var body: some View {
        SettingsGroup("Word Editing") {
            SettingsRow(
                title: Text("Edit words with Tab"),
                detail: Text("Tab and Shift-Tab move between words in Chinese sentences before punctuation rules apply. Shift-Left and Shift-Right resize by syllable. Choose a replacement by number and press Space to commit. While the candidate window is visible, Tab stays in SI even if word editing is off or unavailable.")
            ) {
                Toggle("Edit words with Tab", isOn: $settings.wordEditingEnabled)
                    .labelsHidden()
            }
        }
    }
}
