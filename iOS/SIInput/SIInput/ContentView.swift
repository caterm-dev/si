import SwiftUI

struct ContentView: View {
    let settings: KeyboardSettings

    var body: some View {
        NavigationStack {
            SettingsView(settings: settings)
                .toolbarVisibility(.hidden, for: .navigationBar)
        }
        .task { await settings.load() }
        .environment(\.locale, settings.profile.displayLanguage.locale)
        .tint(.siAccent)
        .preferredColorScheme(settings.profile.theme == .system ? nil : settings.profile.theme == .dark ? .dark : .light)
    }
}

#Preview {
    ContentView(settings: KeyboardSettings())
}
