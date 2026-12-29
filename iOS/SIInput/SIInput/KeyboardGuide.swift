import SwiftUI

struct KeyboardGuide: View {
    var body: some View {
        List {
            Section {
                Label("Open Settings → General → Keyboard → Keyboards.", systemImage: "1.circle.fill")
                Label("Tap Add New Keyboard and select SI Keyboard.", systemImage: "2.circle.fill")
                Label("Hold the globe key in a text field and select SI Keyboard.", systemImage: "3.circle.fill")
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link(destination: url) {
                        Label("Open App Settings", systemImage: "arrow.up.forward.app")
                    }
                }
            } header: {
                Text("Enable SI Keyboard")
            } footer: {
                Text("Typing and learning do not require Full Access. Key vibration in other apps does.")
            }
            Section {
                Label("Press Space to accept the first candidate.", systemImage: "space")
                Label("Press Return to insert the original spelling.", systemImage: "return")
                Label("Tap a suggestion or quick reply to insert it.", systemImage: "hand.tap")
                Label("Smart spacing separates English words and adds a space between Chinese and English.",
                      systemImage: "arrow.left.and.right")
            } header: {
                Text("Typing tips")
            } footer: {
                Text("Reopen the keyboard to apply changes.")
            }
        }
        .navigationTitle("Setup")
    }
}
