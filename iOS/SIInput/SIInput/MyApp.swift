import SwiftUI

@main struct MyApp: App {
    @State private var settings = KeyboardSettings()

    var body: some Scene {
        WindowGroup {
            ContentView(settings: settings)
        }
    }
}
