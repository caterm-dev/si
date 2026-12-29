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
                        KeyboardLayoutSettings(layout: $settings.profile.keyboardLayout)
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
                        KeyHapticsSettings(strength: $settings.profile.keyHaptics)
                    }
                    SettingsGroup(title: "Customize") {
                        SettingsLink(title: "Layout lab", symbol: "keyboard", color: .orange) {
                            LayoutLabView(settings: settings)
                        }
                        SettingsLink(title: "Appearance", symbol: "paintpalette.fill", color: .purple,
                                     detail: settings.profile.theme.title) {
                            AppearanceSettings(profile: $settings.profile)
                        }
                        SettingsLink(title: "Personal phrases", symbol: "text.book.closed.fill", color: .blue,
                                     detail: Text(settings.profile.phrases.count, format: .number)) {
                            PhraseList(phrases: $settings.profile.phrases)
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
