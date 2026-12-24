import SwiftUI

struct KeyboardBanner: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Bilingual typing")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    Text("Try keyboard")
                    Image(systemName: "arrow.right")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .font(.subheadline.bold())
                .foregroundStyle(Color(red: 0.04, green: 0.29, blue: 0.30))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.white, in: .capsule)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            if !typeSize.isAccessibilitySize {
                KeycapArtwork()
                    .frame(maxWidth: 166, maxHeight: 112)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, 22)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: 132)
        .background {
            LinearGradient(colors: [Color(red: 0.04, green: 0.26, blue: 0.31),
                                    Color(red: 0.05, green: 0.43, blue: 0.43),
                                    Color(red: 0.15, green: 0.60, blue: 0.55)],
                           startPoint: .bottomLeading, endPoint: .topTrailing)
                .overlay(alignment: .trailing) {
                    ForEach(0..<5) { index in
                        Ellipse()
                            .stroke(.white.opacity(0.14), lineWidth: 1)
                            .frame(width: 245 + CGFloat(index * 34), height: 90 + CGFloat(index * 26))
                            .rotationEffect(.degrees(-32))
                            .offset(x: 18 + CGFloat(index * 17), y: 12)
                    }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
        }
        .clipShape(.rect(cornerRadius: 26))
        .contentShape(.rect(cornerRadius: 26))
        .shadow(color: .black.opacity(0.09), radius: 8, y: 5)
    }
}

private struct KeycapArtwork: View {
    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 166, proxy.size.height / 112)
            ZStack {
                key("A", face: Color(red: 0.55, green: 0.95, blue: 0.84), edge: .teal)
                    .rotationEffect(.degrees(15))
                    .offset(x: 32, y: 10)
                key("中", face: Color(red: 1, green: 0.99, blue: 0.93), edge: .gray)
                    .rotationEffect(.degrees(-13))
                    .offset(x: -26, y: -14)
                Image(systemName: "sparkle").font(.system(size: 17)).offset(x: 18, y: -43)
                Image(systemName: "sparkle").font(.system(size: 12)).offset(x: -63, y: 33)
            }
            .foregroundStyle(.white)
            .scaleEffect(scale)
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
    }

    private func key(_ legend: String, face: Color, edge: Color) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        return Text(verbatim: legend)
            .font(.system(size: 33, weight: .bold, design: .rounded))
            .foregroundStyle(Color(red: 0.05, green: 0.34, blue: 0.36))
            .frame(width: 66, height: 64)
            .background(shape.fill(LinearGradient(colors: [.white.opacity(0.4), .clear],
                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .background(face, in: shape)
                .overlay(shape.strokeBorder(.white.opacity(0.6), lineWidth: 1.5)))
            .background(shape.fill(face).overlay(shape.fill(edge.opacity(0.45))).offset(y: 6))
            .shadow(color: .black.opacity(0.22), radius: 6, y: 8)
    }
}
