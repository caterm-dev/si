import SwiftUI

struct LearningPrivacyView: View {
    var body: some View {
        List {
            Section {
                Label("Tap the person icon on the SI keyboard to change learning settings or manage saved data.",
                      systemImage: "person.crop.circle")
                    .font(.headline)
                VStack(alignment: .leading, spacing: 6) {
                    SettingsLabel("Sentence Learning", "text.alignleft", .teal)
                    Text("On by default. Return can teach SI words and word sequences from the current line, including pasted text.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    SettingsLabel("Personal Learning", "person.fill", .indigo)
                    Text("Off by default. SI can remember the words you choose to improve candidate ranking.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            } footer: {
                Text("Practice never learns.")
            }
            Section("Privacy") {
                Label("Full Access is not required.", systemImage: "lock.shield")
                    .font(.headline)
                Text("SI converts text on this device. Nearby text is used temporarily for ranking and next-word suggestions.")
                Text("Only saved settings and personal phrases are shared with the keyboard.")
            }
        }
        .navigationTitle("Learning & privacy")
    }
}
