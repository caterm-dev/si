import SwiftUI
#if SWIFT_PACKAGE
import SICore
#endif

struct TypingSettingsPage: View {
    @Bindable var settings: LanguageSettings

    var body: some View {
        SettingsGroup("Composition") {
            SettingsRow(
                title: Text("Local model ranking"),
                detail: Text("Use preceding text to help rank whole-input candidates on this Mac.")
            ) {
                Toggle("Local model ranking", isOn: $settings.localModelRankingEnabled)
                    .labelsHidden()
            }
            Divider()
            SettingsRow(
                title: Text("Use large ranking model"),
                detail: Text("Turn off to use the small model.")
            ) {
                Toggle("Use large ranking model", isOn: $settings.useLargeModel)
                    .labelsHidden()
            }
            .disabled(!settings.localModelRankingEnabled)
            Divider()
            SettingsRow(
                title: Text("Pinyin correction"),
                detail: Text("Offer spelling suggestions. Press Space to accept a correction highlighted in first place.")
            ) {
                Toggle("Pinyin correction", isOn: $settings.pinyinCorrectionEnabled)
                    .labelsHidden()
            }
            Divider()
            SettingsRow(
                title: Text("Show punctuation candidates"),
                detail: Text("Offer English or Chinese symbols for common punctuation keys.")
            ) {
                Toggle("Show punctuation candidates", isOn: $settings.punctuationCandidatesEnabled)
                    .labelsHidden()
            }
            Divider()
            SettingsRow(
                title: Text("Punctuation during composition"),
                detail: Text(L10n.text(settings.punctuationBehavior.explanation))
            ) {
                Picker("Punctuation during composition", selection: $settings.punctuationBehavior) {
                    ForEach(PunctuationBehavior.allCases) { behavior in
                        Text(L10n.text(behavior.displayName)).tag(behavior)
                    }
                }
                .labelsHidden()
            }
        }
    }
}
