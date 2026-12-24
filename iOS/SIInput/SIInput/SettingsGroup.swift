import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: LocalizedStringKey
    var note: LocalizedStringKey? = nil
    @ViewBuilder let content: Content

    private var heading: some View {
        Text(title).font(.headline).accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    heading
                    Spacer()
                    if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
                VStack(alignment: .leading) {
                    heading
                    if let note { Text(note).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .padding(.horizontal, 4)
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(rows) { row in
                        if row.id != rows.first?.id {
                            Divider().padding(.leading, 60)
                        }
                        row
                            .buttonStyle(.plain)
                            .padding(.horizontal)
                            .padding(.vertical, 4)
                            .frame(minHeight: 52)
                    }
                }
            }
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: .rect(cornerRadius: 22))
        }
    }
}

struct SettingsLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color

    init(_ title: LocalizedStringKey, _ symbol: String, _ color: Color) {
        self.title = title
        self.symbol = symbol
        self.color = color
    }

    var body: some View {
        HStack(spacing: 12) {
            SettingsIcon(symbol: symbol, color: color)
            Text(title)
                .multilineTextAlignment(.leading)
        }
        .frame(minHeight: 44)
    }
}

struct SettingsLink<Destination: View>: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    var detail: Text? = nil
    @ViewBuilder let destination: Destination
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationLink {
            destination
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    SettingsLabel(title, symbol, color)
                    if typeSize.isAccessibilitySize {
                        detail.foregroundStyle(.secondary).padding(.leading, 44)
                    }
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    detail.foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.footnote.bold())
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .contentShape(.rect)
        }
    }
}
