import SwiftUI

extension Color {
    static let siAccent = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.30, green: 0.83, blue: 0.76, alpha: 1)
            : UIColor(red: 0.02, green: 0.48, blue: 0.45, alpha: 1)
    })
}

struct SettingsIcon: View {
    let symbol: String
    let color: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color.gradient, in: .rect(cornerRadius: 10))
            .accessibilityHidden(true)
    }
}
