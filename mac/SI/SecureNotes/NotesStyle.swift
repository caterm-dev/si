import SwiftUI

enum NotesStyle {
    static let teal = Color(red: 0.035, green: 0.46, blue: 0.43)
    static let mint = Color(red: 0.28, green: 0.84, blue: 0.74)
    static let paper = Color(nsColor: .textBackgroundColor)
    static let surface = Color(nsColor: .windowBackgroundColor)
    static let radius: CGFloat = 14

    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? mint : teal
    }
}

struct NotesHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 13) {
            ZStack {
                RoundedRectangle(cornerRadius: 9)
                    .fill(LinearGradient(colors: [NotesStyle.mint, NotesStyle.teal],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .overlay {
                        RoundedRectangle(cornerRadius: 9).strokeBorder(.black.opacity(0.09))
                    }
                Rectangle().fill(.black.opacity(0.12)).frame(width: 1).offset(x: -12)
                Image(systemName: "lock.fill")
                    .font(.title2)
                    .foregroundStyle(.white)
                    .offset(x: 3)
            }
            .frame(width: 38, height: 42)
            .shadow(color: NotesStyle.teal.opacity(0.18), radius: 4, y: 2)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title))
                    .font(.title2.bold())
                    .accessibilityAddTraits(.isHeader)
                Text(L10n.text(subtitle))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct NotesProgress: View {
    let progress: Progress
    let cancel: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ProgressView(progress)
                .progressViewStyle(NotesProgressStyle())
                .frame(maxWidth: .infinity)
            Button(L10n.text("Cancel"), action: cancel)
        }
    }
}

private struct NotesProgressStyle: ProgressViewStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            ProgressView(value: configuration.fractionCompleted)
                .progressViewStyle(.linear)
            if let fraction = configuration.fractionCompleted {
                Text(fraction, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }
}
