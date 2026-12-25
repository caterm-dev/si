import SwiftUI
import SICore

struct LearningDataView: View {
    let learning: PersonalLearning
    let sentences: KeyboardSentenceLearning
    private enum Deletion { case sentences, words }
    @State private var confirming: Deletion?

    var body: some View {
        List {
            Section("Sentence Learning") {
                if let summary = sentences.summary {
                    Text("\(summary.words) words · \(summary.sequences) phrases")
                        .font(.headline)
                    Text("Phrases count distinct sequences of 2–5 words. Repeated learning increases frequency, not these totals.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if sentences.busy {
                    ProgressView("Loading totals…")
                }
                Text("On Return, SI learns from the available line before the cursor, including pasted text. Only words and counts stay on this device. Turning this off keeps the data and stops using it.")
                    .font(.footnote).foregroundStyle(.secondary)
                if let error = sentences.error {
                    Text(LocalizedStringKey(error)).foregroundStyle(.red)
                    Button("Retry") { sentences.retry() }
                }
                if confirming == .sentences {
                    Button("Confirm Clear Sentence Data", role: .destructive) {
                        sentences.clear()
                        confirming = nil
                    }
                    .disabled(sentences.busy)
                    Button("Cancel") { confirming = nil }
                } else {
                    Button("Clear Sentence Data", role: .destructive) { confirming = .sentences }
                        .disabled(sentences.busy)
                }
            }
            Section("Personal Learning") {
                if let error = learning.error {
                    Text(LocalizedStringKey(error)).foregroundStyle(.red)
                    if learning.ready { Button("Retry") { learning.save() } }
                }
                if learning.ready {
                    Text("Stores up to 5,000 word choices on this device. Turning this off keeps saved words but stops using and learning them.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !learning.entries.isEmpty {
                        if confirming == .words {
                            Button("Confirm Delete All", role: .destructive) { learning.clear(); confirming = nil }
                            Button("Cancel") { confirming = nil }
                        } else {
                            Button("Delete All Learned Words", role: .destructive) { confirming = .words }
                        }
                        ForEach(learning.entries) { entry in
                            HStack {
                                Text(entry.preference.text)
                                Text(entry.preference.input).font(.caption).foregroundStyle(.secondary)
                                Spacer()
                                Button("Delete", systemImage: "trash", role: .destructive) { learning.delete(entry.id) }
                                    .labelStyle(.iconOnly)
                                    .buttonStyle(.borderless)
                                    .accessibilityHint(Text(verbatim: entry.preference.text))
                            }
                        }
                    }
                }
            }
        }
        .contentMargins(.top, 0, for: .scrollContent)
    }
}
