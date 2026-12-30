import SwiftUI

/// Uses the same KeyboardView/session as SIKeyboard, including every function key.
struct LayoutLabView: View {
    @Bindable var settings: KeyboardSettings
    @State private var sampleIndex = 0
    @State private var trial = KeyboardLayoutTrial(target: KeyboardLayoutSample.all[0].spelling)
    @State private var text = PracticeText()
    @State private var marked = KeyboardSpelling()
    @State private var timing = false
    @State private var results: [KeyboardLayout: KeyboardLayoutTrial] = [:]
    @State private var resetID = UUID()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var verticalSize

    private var sample: KeyboardLayoutSample { KeyboardLayoutSample.all[sampleIndex] }
    private var practiceText: Text {
        let before = Text(marked.beforeCaret).underline(color: .blue)
        let after = Text(marked.afterCaret).underline(color: .blue)
        let caret = Text("▏").foregroundStyle(.blue)
        return Text("\(text.before)\(before)\(caret)\(after)\(text.after)")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Practice with the real SI keyboard. This layout choice also applies to the keyboard in other apps when it next opens.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Picker("Keyboard layout", selection: $settings.profile.keyboardLayout) {
                        ForEach(KeyboardLayout.allCases, id: \.self) { choice in
                            Text(LocalizedStringKey(choice.title)).tag(choice)
                        }
                    }
                    .pickerStyle(.menu)
                    .disabled(timing)
                    Text(verbatim: sample.phrase).font(.headline)
                    Text(verbatim: sample.spelling).font(.footnote.monospaced()).foregroundStyle(.secondary)
                    practiceText
                        .font(.title2)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                        .padding()
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 16))
                        .accessibilityLabel(Text(verbatim: text.before + marked.beforeCaret + marked.afterCaret + text.after))
                    Text("Confirm candidates into the field before finishing. Errors compare the committed text with the target sentence.")
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(KeyboardLayout.allCases, id: \.self) { choice in
                        if let result = results[choice] { LayoutLabResultRow(layout: choice, trial: result) }
                    }
                    HStack {
                        Button(timing ? "Finish trial" : "Start timed trial", action: toggleTrial)
                            .disabled(timing && trial.startedAt == nil)
                        Spacer()
                        Button("Next phrase", action: nextSample).disabled(timing)
                    }
                    .buttonStyle(.bordered)
                }
                .padding()
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            DemoKeyboard(text: $text, marked: $marked, profile: settings.profile,
                         recordGroup: recordGroup, recordDelete: recordDelete)
                .id(resetID)
                .frame(height: KeyboardView.height(compact: verticalSize == .compact,
                                                  layout: settings.profile.keyboardLayout))
                .allowsHitTesting(!trial.isFinished)
                .background(alignment: .bottom) {
                    Color(uiColor: KeyboardView.background).ignoresSafeArea(edges: .bottom)
                }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Layout lab")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Reset", systemImage: "arrow.counterclockwise", action: reset) }
        .onChange(of: settings.profile.keyboardLayout) { reset() }
        .onChange(of: scenePhase) { if scenePhase != .active, timing { reset() } }
    }

    private func recordGroup(_ letters: String) { trial.recordLetterPress() }
    private func recordDelete() { trial.recordBackspace() }

    private func reset() {
        trial = KeyboardLayoutTrial(target: sample.spelling)
        text = PracticeText()
        marked = KeyboardSpelling()
        resetID = UUID()
        timing = false
    }

    private func toggleTrial() {
        if timing {
            trial.finish(output: text.before + text.after, targetText: sample.phrase)
            guard trial.isFinished else { return }
            results[settings.profile.keyboardLayout] = trial
            timing = false
        } else {
            reset()
            timing = true
        }
    }

    private func nextSample() {
        sampleIndex = (sampleIndex + 1) % KeyboardLayoutSample.all.count
        results = [:]
        reset()
    }
}
