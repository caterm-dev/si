import SwiftUI

struct ContentView: View {
    @State private var text = ""
    @State private var marked = KeyboardSpelling()
    @State private var showingSettings = false
    let settings: KeyboardSettings
    @State private var resetID = UUID()
    @Environment(\.verticalSizeClass) private var verticalSize

    private var practiceText: Text {
        let leading = Text(marked.beforeCaret).underline(color: .blue)
        let trailing = Text(marked.afterCaret).underline(color: .blue)
        let caret = Text("▏").foregroundStyle(.blue)
        return Text("\(text)\(leading)\(caret)\(trailing)")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    practiceText
                        .font(.title2)
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty && marked == KeyboardSpelling() {
                                Text("Try typing here")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 9)
                            }
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, verticalSize == .compact ? 4 : 22)
                        .accessibilityLabel(text.isEmpty && marked == KeyboardSpelling()
                            ? Text("Try typing here") : Text(verbatim: text + marked.beforeCaret + marked.afterCaret))
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                .padding(.horizontal)
                .padding(.top, verticalSize == .compact ? 0 : 8)

                HStack {
                    Label("Practice", systemImage: "keyboard")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        text = ""
                        marked = KeyboardSpelling()
                        resetID = UUID()
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, 22)
                .frame(minHeight: verticalSize == .compact ? 36 : 48)

                DemoKeyboard(text: $text, marked: $marked, profile: settings.profile)
                    .id(resetID)
                    .frame(height: KeyboardView.height(compact: verticalSize == .compact))
                    .background(alignment: .bottom) {
                        Color(uiColor: KeyboardView.background)
                            .ignoresSafeArea(edges: .bottom)
                            .padding(.top, 32)
                    }
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("SI Keyboard")
            .navigationBarTitleDisplayMode(verticalSize == .compact ? .inline : .large)
            .toolbar {
                Button("Settings", systemImage: "gearshape") { showingSettings = true }
                    .labelStyle(.titleAndIcon)
            }
            .sheet(isPresented: $showingSettings) { SettingsView(settings: settings) }
            .task { await settings.load() }
        }
        .environment(\.locale, settings.profile.displayLanguage.locale)
        .tint(.teal)
        .preferredColorScheme(settings.profile.theme == .system ? nil : settings.profile.theme == .dark ? .dark : .light)
    }
}

#Preview {
    ContentView(settings: KeyboardSettings())
}
