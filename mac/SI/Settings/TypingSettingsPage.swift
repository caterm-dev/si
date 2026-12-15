import SwiftUI
#if SWIFT_PACKAGE
import SICore
#endif

struct TypingSettingsPage: View {
    @Bindable var settings: LanguageSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ApplicationPassthroughSection(settings: settings)
            SettingsGroup("Composition") {
                SettingsRow(
                    title: Text("AI ranking"),
                    detail: Text("Use preceding text to help rank whole-input candidates on this Mac.")
                ) {
                    Toggle("AI ranking", isOn: $settings.aiRankingEnabled)
                        .labelsHidden()
                }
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
}
