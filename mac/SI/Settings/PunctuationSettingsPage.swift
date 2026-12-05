import SwiftUI
#if SWIFT_PACKAGE
import SICore
#endif

struct PunctuationSettingsPage: View {
    @Bindable var settings: LanguageSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            SettingsGroup("Punctuation style") {
                SettingsRow(
                    title: Text("Default punctuation"),
                    detail: Text("Choose Chinese or English punctuation during normal conversion. English mode always passes punctuation through.")
                ) {
                    Picker("Default punctuation", selection: $settings.punctuationConfiguration.defaultStyle) {
                        ForEach(PunctuationStyle.allCases) { style in
                            Text(L10n.text(style.displayName)).tag(style)
                        }
                    }
                    .labelsHidden()
                }
            }
            SettingsGroup("Customize punctuation") {
                Text("Each key can follow the default or use its own style. Periods, slashes and Pinyin apostrophes remain editable during composition.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                ForEach(PunctuationSymbol.allCases) { symbol in
                    Divider()
                    SettingsRow(title: Text(L10n.text(symbol.displayName))) {
                        Picker(L10n.text(symbol.displayName), selection: $settings.punctuationConfiguration.overrides[symbol]) {
                            Text("Follow default").tag(nil as PunctuationStyle?)
                            Text(verbatim: L10n.format("English (%@)", symbol.rawValue))
                                .tag(PunctuationStyle.english as PunctuationStyle?)
                            Text(verbatim: L10n.format("Chinese (%@)", symbol.chinese))
                                .tag(PunctuationStyle.chinese as PunctuationStyle?)
                        }
                        .labelsHidden()
                    }
                }
                Divider()
                Button("Restore Default Punctuation") {
                    settings.punctuationConfiguration = PunctuationConfiguration()
                }
                Text("By default, comma and period use Chinese punctuation; all other symbols use English punctuation.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
