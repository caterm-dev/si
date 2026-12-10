import AppKit

public struct CandidateAppearance: Codable, Equatable, Sendable {
    // An empty name follows the system font; named fonts use AppKit's glyph fallback.
    public var fontName = ""
    public var fontSize = 15.0
    public var usesCustomColors = false
    public var background: UInt32 = 0xFFFEFB
    public var text: UInt32 = 0x202124
    public var selection: UInt32 = 0x0066CC
    public var selectionText: UInt32 = 0xFFFFFF

    public static let fontSizeRange = 12.0...32.0

    public init() {}

    public var validated: Self {
        var result = self
        result.fontSize = fontSize.isFinite ? min(32, max(12, fontSize)) : 15
        for key in [\Self.background, \.text, \.selection, \.selectionText] {
            if result[keyPath: key] > 0xFFFFFF { result[keyPath: key] = Self()[keyPath: key] }
        }
        return result
    }

    @MainActor public var font: NSFont {
        let size = validated.fontSize
        return NSFont(name: fontName, size: size) ?? .systemFont(ofSize: size)
    }

    public static func color(_ rgb: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255,
                green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }

    public static func rgb(_ color: NSColor) -> UInt32? {
        guard let color = color.usingColorSpace(.sRGB) else { return nil }
        func channel(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return (channel(color.redComponent) << 16) | (channel(color.greenComponent) << 8) | channel(color.blueComponent)
    }
}
