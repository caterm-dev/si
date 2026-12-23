import SwiftUI

struct AppLearningProfileRow: View {
    let words: Int
    let grams: Int
    let settings: AppLearningSettings

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Shared App Learning Data")
                Text(L10n.format("%ld words · %ld word grams", words, grams))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button("View Data…") { AppLearningDataWindowController.show(settings: settings) }
                .disabled(settings.isClearing)
        }
        .padding(.vertical, 4)
    }
}
