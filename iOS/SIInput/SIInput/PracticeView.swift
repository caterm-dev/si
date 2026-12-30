import SwiftUI

struct PracticeView: View {
    @State private var text = PracticeText()
    @State private var marked = KeyboardSpelling()
    @State private var showingSettings = false
    let settings: KeyboardSettings
    @State private var resetID = UUID()
    @Environment(\.verticalSizeClass) private var verticalSize

    private var isEmpty: Bool {
        text.before.isEmpty && text.after.isEmpty && marked == KeyboardSpelling()
    }

    private var practiceText: Text {
        let leading = Text(marked.beforeCaret).underline(color: .blue)
        let trailing = Text(marked.afterCaret).underline(color: .blue)
        let caret = Text("▏").foregroundStyle(.blue)
        return Text("\(text.before)\(leading)\(caret)\(trailing)\(text.after)")
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                practiceText
                    .font(.title2)
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .topLeading) {
                        if isEmpty {
                            Text("Try typing here")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                                .padding(.leading, 9)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, verticalSize == .compact ? 4 : 22)
                    .accessibilityLabel(isEmpty ? Text("Try typing here")
                        : Text(verbatim: text.before + marked.beforeCaret + marked.afterCaret + text.after))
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
                    text = PracticeText()
                    marked = KeyboardSpelling()
                    resetID = UUID()
                }
            }
            .font(.subheadline)
            .padding(.horizontal, 22)
            .frame(minHeight: verticalSize == .compact ? 36 : 48)

            DemoKeyboard(text: $text, marked: $marked, profile: settings.profile)
                .id(resetID)
                .frame(height: KeyboardView.height(compact: verticalSize == .compact,
                                                  layout: settings.profile.keyboardLayout))
                .background(alignment: .bottom) {
                    Color(uiColor: KeyboardView.background)
                        .ignoresSafeArea(edges: .bottom)
                        .padding(.top, 32)
                }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Try keyboard")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView(settings: settings, inPractice: true)
                    .navigationTitle("Keyboard Settings")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("Done") { showingSettings = false } }
            }
        }
    }
}
