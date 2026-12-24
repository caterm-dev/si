import SwiftUI

extension KeyboardProfile.Theme {
    var title: Text {
        switch self {
        case .system: Text("System")
        case .light: Text("Light")
        case .dark: Text("Dark")
        }
    }
}

struct AppearanceSettings: View {
    @Binding var profile: KeyboardProfile
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Form {
            Section("Theme") {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout()) : AnyLayout(HStackLayout())
                layout {
                    ForEach(KeyboardProfile.Theme.allCases, id: \.self) { theme in
                        Button {
                            profile.theme = theme
                        } label: {
                            VStack(spacing: 10) {
                                ThemeSample(theme: theme)
                                    .padding(4)
                                    .overlay {
                                        if theme == profile.theme {
                                            RoundedRectangle(cornerRadius: 15)
                                                .strokeBorder(Color.siAccent, lineWidth: 2)
                                        }
                                    }
                                HStack(spacing: 4) {
                                    if theme == profile.theme {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                    }
                                    theme.title.font(.subheadline)
                                }
                                .foregroundStyle(theme == profile.theme ? Color.siAccent : .primary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(theme.title)
                        .accessibilityAddTraits(theme == profile.theme ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            }
            Section("Candidate size") {
                HStack(spacing: 20) {
                    Text(verbatim: "你好")
                    Text(verbatim: "世界")
                    Text(verbatim: "hello")
                }
                .font(.system(size: CGFloat(profile.candidateSize)))
                .frame(maxWidth: .infinity, minHeight: 65)
                .background(Color(uiColor: KeyboardView.background), in: .rect(cornerRadius: 14))
                .accessibilityLabel("Candidate preview")
                Stepper("Candidates · \(profile.candidateSize) pt", value: $profile.candidateSize, in: 14...28)
            }
            Section {
                Picker("Display language", selection: $profile.displayLanguage) {
                    Text("Follow System").tag(KeyboardLanguage.system)
                    Text(verbatim: "中文（简体）").tag(KeyboardLanguage.simplifiedChinese)
                    Text(verbatim: "English").tag(KeyboardLanguage.english)
                }
            } footer: {
                Text("Reopen the keyboard to apply changes.")
            }
        }
        .navigationTitle("Appearance")
    }
}

private struct ThemeSample: View {
    let theme: KeyboardProfile.Theme

    var body: some View {
        HStack(spacing: 0) {
            if theme != .dark { keys.environment(\.colorScheme, .light) }
            if theme != .light { keys.environment(\.colorScheme, .dark) }
        }
        .frame(maxWidth: 160)
        .clipShape(.rect(cornerRadius: 11))
        .accessibilityHidden(true)
    }

    private var keys: some View {
        VStack(spacing: 3) {
            ForEach(0..<2) { _ in
                HStack(spacing: 3) {
                    ForEach(0..<(theme == .system ? 3 : 6), id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(uiColor: KeyboardView.keyColor))
                    }
                }
            }
            Capsule()
                .fill(Color(uiColor: KeyboardView.keyColor))
                .padding(.horizontal, 6)
        }
        .padding(6)
        .frame(height: 55)
        .background(Color(uiColor: KeyboardView.background))
    }
}
