import SwiftUI
import SICore

struct SettingsView: View {
    @Bindable var settings: KeyboardSettings
    var inPractice = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if !inPractice {
                    HStack {
                        Text("SI Keyboard")
                            .font(.largeTitle.bold())
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        NavigationLink {
                            KeyboardGuide()
                        } label: {
                            Label("Setup", systemImage: "book")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .frame(minHeight: 44)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .capsule)
                        }
                    }
                    NavigationLink {
                        PracticeView(settings: settings)
                    } label: {
                        KeyboardBanner()
                    }
                    .buttonStyle(.plain)
                }
                if let error = settings.error {
                    VStack(alignment: .leading) {
                        Label(LocalizedStringKey(error), systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Button("Retry") {
                            if settings.ready { settings.save() }
                            else { Task { await settings.load() } }
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                }
                if settings.ready {
                    SettingsGroup(title: "Typing", note: "Reopen the keyboard to apply changes.") {
                        Toggle(isOn: $settings.profile.correction) {
                            SettingsLabel("Pinyin correction", "checkmark.circle.fill", .blue)
                        }
                        Toggle(isOn: $settings.profile.ranking) {
                            SettingsLabel("AI ranking", "sparkles", .indigo)
                        }
                        Toggle(isOn: $settings.profile.nextWordSuggestions) {
                            SettingsLabel("Next-word suggestions", "ellipsis.bubble.fill", .teal)
                        }
                        Toggle(isOn: $settings.profile.smartSpacing) {
                            SettingsLabel("Smart word spacing", "space", .orange)
                        }
                    }
                    SettingsGroup(title: "Customize") {
                        SettingsLink(title: "Appearance", symbol: "paintpalette.fill", color: .purple,
                                     detail: settings.profile.theme.title) {
                            AppearanceSettings(profile: $settings.profile)
                        }
                        SettingsLink(title: "Personal phrases", symbol: "text.book.closed.fill", color: .blue,
                                     detail: Text(settings.profile.phrases.count, format: .number)) {
                            PhraseList(phrases: $settings.profile.phrases)
                        }
                        SettingsLink(title: "Punctuation", symbol: "quote.opening", color: .orange) {
                            punctuation
                        }
                        SettingsLink(title: "Quick commands", symbol: "bolt.fill", color: .pink) {
                            commands
                        }
                        SettingsLink(title: "Learning & privacy", symbol: "hand.raised.fill", color: .teal) {
                            LearningPrivacyView()
                        }
                    }
                } else if settings.error == nil {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationBarTitleDisplayMode(.inline)
    }

    private var punctuation: some View {
        Form {
            Section {
                Picker("During composition", selection: $settings.profile.punctuationBehavior) {
                    ForEach(PunctuationBehavior.allCases) { behavior in
                        let title = behavior == .smart ? "Smart Punctuation" : behavior.displayName
                        Text(LocalizedStringKey(title)).tag(behavior.rawValue)
                    }
                }
                .pickerStyle(.inline)
            } footer: {
                switch settings.profile.behavior {
                case .smart: Text("Common marks confirm a whole Chinese or mixed result. Chinese endings use your punctuation styles.")
                case .confirmCandidate: Text("Confirm a whole Chinese or mixed result and keep the mark unchanged.")
                case .asTyped: Text("Keep symbols editable in the spelling, including URLs and code.")
                }
            }
            Toggle("Punctuation candidates", isOn: $settings.profile.punctuationCandidates)
            Section("Output") {
                Picker("Default", selection: $settings.profile.punctuation.defaultStyle) {
                    ForEach([PunctuationStyle.english, .chinese]) { Text(LocalizedStringKey($0.displayName)).tag($0) }
                }
                ForEach(PunctuationSymbol.allCases) { symbol in
                    Picker(LocalizedStringKey(symbol.displayName), selection: $settings.profile.punctuation.overrides[symbol]) {
                        Text("Default").tag(PunctuationStyle?.none)
                        Text(symbol.rawValue).tag(PunctuationStyle.english)
                        Text(symbol.chinese).tag(PunctuationStyle.chinese)
                    }
                }
                Button("Restore Punctuation Styles") { settings.profile.punctuation = KeyboardProfile.defaultPunctuation }
            }
        }
        .navigationTitle("Punctuation")
    }

    private var commands: some View {
        Form {
            Section {
                Toggle("Quick commands", isOn: $settings.profile.commands.enabled)
            } footer: {
                Text("Type a command and tap its arrow in the candidate bar to insert a new value.")
            }
            if settings.profile.commands.enabled {
                Section {
                    Toggle("uuid", isOn: $settings.profile.commands.uuidEnabled)
                    Toggle("time", isOn: $settings.profile.commands.timeEnabled)
                    Toggle("date", isOn: $settings.profile.commands.dateEnabled)
                    Picker("Date format", selection: $settings.profile.commands.dateFormat) {
                        ForEach(QuickCommandDateFormat.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                Section("Password") {
                    Toggle("pwd", isOn: $settings.profile.commands.passwordEnabled)
                    Stepper("Length · \(settings.profile.commands.passwordLength)",
                            value: $settings.profile.commands.passwordLength, in: 8...64)
                    Picker("Letter case", selection: $settings.profile.commands.passwordLetterCase) {
                        ForEach(QuickCommandLetterCase.allCases, id: \.self) { Text(LocalizedStringKey($0.rawValue.capitalized)).tag($0) }
                    }
                    Toggle("Digits", isOn: $settings.profile.commands.passwordIncludesDigits)
                    Toggle("Symbols", isOn: $settings.profile.commands.passwordIncludesSymbols)
                }
            }
        }
        .navigationTitle("Quick Commands")
    }
}
