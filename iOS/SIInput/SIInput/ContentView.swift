import SwiftUI

struct ContentView: View {
    @State private var text = ""
    @State private var showingSetup = false
    @Environment(\.verticalSizeClass) private var verticalSize

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView {
                    Text("\(text)\(Text("▏").foregroundStyle(.teal))")
                        .font(.title2)
                        .lineSpacing(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .topLeading) {
                            if text.isEmpty {
                                Text("Try typing here")
                                    .font(.title2)
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 9)
                            }
                        }
                        .padding(22)
                        .accessibilityLabel(text.isEmpty ? "Try typing here" : text)
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))
                .padding(.horizontal)
                .padding(.top, 8)

                HStack {
                    Label("Keyboard demo", systemImage: "keyboard")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear", systemImage: "xmark.circle.fill") { text = "" }
                        .disabled(text.isEmpty)
                }
                .font(.subheadline)
                .padding(.horizontal, 22)
                .frame(minHeight: 48)

                DemoKeyboard(text: $text)
                    .frame(height: verticalSize == .compact ? 172 : 232)
                    .background(Color(uiColor: .systemGray5).ignoresSafeArea(edges: .bottom))
            }
            .background(Color(uiColor: .systemGroupedBackground))
            .navigationTitle("SI Keyboard")
            .navigationBarTitleDisplayMode(verticalSize == .compact ? .inline : .large)
            .toolbar {
                Button("Set Up", systemImage: "gearshape") { showingSetup = true }
                    .labelStyle(.titleAndIcon)
            }
            .sheet(isPresented: $showingSetup) {
                NavigationStack {
                    List {
                        Section {
                            Label("Open Settings → General → Keyboard → Keyboards.", systemImage: "1.circle")
                            Label("Tap Add New Keyboard and select SI Keyboard.", systemImage: "2.circle")
                            Label("In a text field, hold the globe key and select SI Keyboard.", systemImage: "3.circle")
                        } footer: {
                            Text("Full Access is not required.")
                        }
                    }
                    .navigationTitle("Set Up SI Keyboard")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        Button("Done") { showingSetup = false }
                    }
                }
                .presentationDetents([.medium, .large])
            }
        }
        .tint(.teal)
    }
}

#Preview {
    ContentView()
}
