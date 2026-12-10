import SwiftUI

struct CandidateAppearanceSettings: View {
    @Bindable var settings: AppearanceSettings
    @State private var fontNames: [String] = []

    var body: some View {
        SettingsGroup("Candidate window") {
            SettingsRow(title: Text("Font")) {
                Picker("Candidate font", selection: $settings.candidateAppearance.fontName) {
                    Text("System font").tag("")
                    ForEach(fontNames, id: \.self) { name in
                        Text(verbatim: name).tag(name)
                    }
                }
                .labelsHidden()
                .frame(width: 180)
            }
            SettingsRow(title: Text("Font size")) {
                HStack {
                    Text(settings.candidateAppearance.fontSize, format: .number.precision(.fractionLength(0)))
                        .monospacedDigit()
                    Stepper("Candidate font size", value: $settings.candidateAppearance.fontSize,
                            in: CandidateAppearance.fontSizeRange, step: 1)
                        .labelsHidden()
                        .accessibilityValue(Text(settings.candidateAppearance.fontSize, format: .number))
                }
            }
            SettingsRow(title: Text("Custom candidate colors")) {
                Toggle("Custom candidate colors", isOn: $settings.candidateAppearance.usesCustomColors)
                    .labelsHidden()
            }
            if settings.candidateAppearance.usesCustomColors {
                SettingsRow(title: Text("Background")) {
                    ColorPicker("Background", selection: colorBinding(\.background), supportsOpacity: false)
                        .labelsHidden()
                }
                SettingsRow(title: Text("Text color")) {
                    ColorPicker("Text color", selection: colorBinding(\.text), supportsOpacity: false)
                        .labelsHidden()
                }
                SettingsRow(title: Text("Selection background")) {
                    ColorPicker("Selection background", selection: colorBinding(\.selection), supportsOpacity: false)
                        .labelsHidden()
                }
                SettingsRow(title: Text("Selected text")) {
                    ColorPicker("Selected text", selection: colorBinding(\.selectionText), supportsOpacity: false)
                        .labelsHidden()
                }
            }
            CandidateAppearancePreview(appearance: settings.candidateAppearance)
            Text("Changes apply immediately. Default colors follow the color scheme. Missing fonts use the system font.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Restore Candidate Defaults", action: restoreDefaults)
        }
        .task { loadFonts() }
    }

    private func colorBinding(_ key: WritableKeyPath<CandidateAppearance, UInt32>) -> Binding<Color> {
        Binding {
            Color(nsColor: CandidateAppearance.color(settings.candidateAppearance[keyPath: key]))
        } set: { value in
            if let rgb = CandidateAppearance.rgb(NSColor(value)) {
                settings.candidateAppearance[keyPath: key] = rgb
            }
        }
    }

    private func loadFonts() {
        // Enumerate fonts only when Settings opens, never while typing.
        fontNames = NSFontManager.shared.availableFonts.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let saved = settings.candidateAppearance.fontName
        if !saved.isEmpty, !fontNames.contains(saved) { fontNames.append(saved) }
    }

    private func restoreDefaults() {
        settings.candidateAppearance = CandidateAppearance()
    }
}
