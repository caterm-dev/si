import SwiftUI

struct LayoutLabResultRow: View {
    let layout: KeyboardLayout
    let trial: KeyboardLayoutTrial

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(layout.title)).font(.headline)
            if let seconds = trial.seconds, let rate = trial.lettersPerMinute {
                Text("Time: \(seconds, format: .number.precision(.fractionLength(1))) s")
                Text("Letter-key presses/min: \(rate, format: .number.precision(.fractionLength(0)))")
            }
            Text("Backspaces: \(trial.backspaces)")
            Text("Remaining edits: \(trial.remainingEdits)")
            if let output = trial.outputText { Text(verbatim: output) }
            if let text = trial.selectedText, let spelling = trial.selectedSpelling {
                Text(verbatim: text)
                Text(verbatim: spelling).foregroundStyle(.secondary)
            }
        }
        .font(.subheadline)
        .monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 14))
    }
}
