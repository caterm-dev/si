import SwiftUI
import UIKit

struct KeyHapticsSettings: View {
    @Binding var strength: KeyboardProfile.KeyHaptics
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.openURL) private var openURL
    @State private var showingAccessGuide = false
    @State private var settingsOpenFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                : AnyLayout(HStackLayout(spacing: 8))
            layout {
                SettingsLabel("Key vibration", "waveform", .pink)
                    .layoutPriority(1)
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Picker("Key vibration", selection: $strength) {
                    ForEach(KeyboardProfile.KeyHaptics.allCases, id: \.self) { value in
                        Text(LocalizedStringKey(value.title)).tag(value)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .accessibilityLabel("Key vibration")
                .fixedSize()
                .tint(.secondary)
            }
            if strength != .off {
                Text("In other apps, key vibration requires Allow Full Access in Settings → General → Keyboard → Keyboards → SI Keyboard. SI processes input on this device.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 44)
                Button("Open App Settings", systemImage: "arrow.up.forward.app", action: openSettings)
                    .frame(minHeight: 44)
                    .padding(.leading, typeSize.isAccessibilitySize ? 0 : 44)
            }
        }
        .onChange(of: strength) { previous, current in
            if previous == .off, current != .off { showingAccessGuide = true }
        }
        .alert("Allow Full Access for vibration", isPresented: $showingAccessGuide) {
            Button("Open App Settings", action: openSettings)
            Button("Not now", role: .cancel) {}
        } message: {
            Text("In SI's app settings, open Keyboards and enable Allow Full Access. Only the active SI keyboard can check this permission. If it is already enabled, return to typing. SI keeps input on this device.")
        }
        .alert("Unable to open Settings", isPresented: $settingsOpenFailed) {
            Button("Done", role: .cancel) {}
        } message: {
            Text("Open Settings → General → Keyboard → Keyboards → SI Keyboard and enable Allow Full Access.")
        }
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            settingsOpenFailed = true
            return
        }
        openURL(url) { accepted in settingsOpenFailed = !accepted }
    }
}
