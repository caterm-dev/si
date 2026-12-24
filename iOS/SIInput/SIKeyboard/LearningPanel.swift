import SwiftUI

struct LearningPanel: View {
    let language: KeyboardLanguage
    let learning: PersonalLearning
    let sentences: KeyboardSentenceLearning
    let close: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var managing = false

    private var sentenceEnabled: Binding<Bool> {
        Binding(get: { sentences.enabled }, set: sentences.setEnabled)
    }

    private var personalEnabled: Binding<Bool> {
        Binding(get: { learning.enabled }, set: { value in
            if value != learning.enabled { learning.toggle() }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if managing {
                    Button {
                        managing = false
                    } label: {
                        Label("Back", systemImage: "chevron.left")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                    }
                }
                Text(managing ? "Manage data" : "Learning settings")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: close) {
                    Text("Done")
                        .font(.subheadline.bold())
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Color.siAccent.opacity(0.13), in: .capsule)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(.rect)
                }
            }
            .padding(.leading, managing ? 0 : 20)
            .padding(.trailing, 12)
            .padding(.vertical, 2)
            if managing {
                LearningDataView(learning: learning, sentences: sentences)
            } else {
                GeometryReader { proxy in
                    let wide = proxy.size.width >= 640 && !typeSize.isAccessibilitySize
                    let layout = wide ? AnyLayout(HStackLayout(spacing: 14)) : AnyLayout(VStackLayout(spacing: 0))
                    ScrollView {
                        layout {
                            Toggle(isOn: sentenceEnabled) {
                                LearningLabel(title: "Sentence Learning", symbol: "text.alignleft", color: .teal,
                                              detail: "Learn the current line on Return, including pasted text.",
                                              error: sentences.error)
                            }
                            .disabled(sentences.busy)
                            Divider().padding(.leading, wide ? 0 : 44)
                            Toggle(isOn: personalEnabled) {
                                LearningLabel(title: "Personal Learning", symbol: "person.fill", color: .indigo,
                                              detail: "Remember confirmed word choices.", error: learning.error)
                            }
                            .disabled(!learning.ready)
                        }
                        .padding(.horizontal, 14)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 20))

                        Button {
                            managing = true
                        } label: {
                            HStack {
                                Label("Manage data", systemImage: "internaldrive")
                                Image(systemName: "chevron.right").imageScale(.small)
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                        }
                    }
                }
                .padding(.horizontal, 12)
            }
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .environment(\.locale, language.locale)
        .tint(.siAccent)
    }
}

private struct LearningLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    let detail: LocalizedStringKey
    let error: String?

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                if let error {
                    Text(LocalizedStringKey(error)).font(.footnote).foregroundStyle(.red)
                } else {
                    Text(detail).font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 68)
    }
}
