import SwiftUI
import SICore

struct SettingsView: View {
    @Bindable var settings: KeyboardSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                if let error = settings.error {
                    Section {
                        Text(LocalizedStringKey(error)).foregroundStyle(.red)
                        Button("Retry") {
                            if settings.ready { settings.save() }
                            else { Task { await settings.load() } }
                        }
                    }
                }
                Section("Enable SI Keyboard") {
                    Label("Open Settings → General → Keyboard → Keyboards.", systemImage: "1.circle")
                    Label("Tap Add New Keyboard and select SI Keyboard.", systemImage: "2.circle")
                    Label("Hold the globe key in a text field and select SI Keyboard.", systemImage: "3.circle")
                    Link("Open App Settings", destination: URL(string: UIApplication.openSettingsURLString)!)
                }
                if settings.ready {
                    Section {
                        Toggle("AI ranking", isOn: $settings.profile.ranking)
                        Toggle("Pinyin correction", isOn: $settings.profile.correction)
                        Toggle("Next-word suggestions", isOn: $settings.profile.nextWordSuggestions)
                        Toggle("Smart word spacing", isOn: $settings.profile.smartSpacing)
                        NavigationLink("Punctuation") { punctuation }
                        NavigationLink("Quick commands") { commands }
                    } header: {
                        Text("Typing")
                    } footer: {
                        Text("Smart spacing separates English words and Chinese–English boundaries. During composition, Space accepts the first result. Tap a suggestion or quick reply to insert it. Return inserts your original spelling. Reopen the system keyboard to refresh settings.")
                    }
                    Section {
                        NavigationLink {
                            PhraseList(phrases: $settings.profile.phrases)
                        } label: {
                            LabeledContent("Personal phrases", value: settings.profile.phrases.count.formatted())
                        }
                    } footer: {
                        Text("Sentence Learning is on by default. Return can learn words and word sequences from the current line, including pasted text. Personal Learning is off by default. Tap the person icon on the system keyboard to change either setting or clear its data. Practice never learns.")
                    }
                    Section("Appearance") {
                        Picker("Display language", selection: $settings.profile.displayLanguage) {
                            Text("Follow System").tag(KeyboardLanguage.system)
                            Text(verbatim: "中文（简体）").tag(KeyboardLanguage.simplifiedChinese)
                            Text(verbatim: "English").tag(KeyboardLanguage.english)
                        }
                        Picker("Theme", selection: $settings.profile.theme) {
                            Text("System").tag(KeyboardProfile.Theme.system)
                            Text("Light").tag(KeyboardProfile.Theme.light)
                            Text("Dark").tag(KeyboardProfile.Theme.dark)
                        }
                        Stepper("Candidates · \(settings.profile.candidateSize) pt",
                                value: $settings.profile.candidateSize, in: 14...28)
                        Text("你好    世界    hello").font(.system(size: CGFloat(settings.profile.candidateSize)))
                    }
                }
                Section("Privacy") {
                    Text("Full Access is not required. SI converts text on this device. Nearby text is used temporarily for ranking and next-word suggestions. Only saved settings and personal phrases are shared with the keyboard.")
                }
            }
            .navigationTitle("Keyboard Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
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
