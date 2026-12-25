import CoreText
import Foundation

struct EmojiFamily: Sendable {
    let base: String
    let choices: [String]

    init(_ base: String, variants: [String] = []) {
        self.base = base
        choices = [base] + variants
    }
}

struct EmojiCatalog: Sendable {
    static let popular = "😂🥹❤️👍🤣😭🙏😊🔥🎉😍🤔😅🥰😎😘👏💪✨🤗😆😋🥳😏😢🫡😁😄🫶🤭".map(String.init)
    let sections: [[EmojiFamily]]

    init(source: String, supports: (String) -> Bool) {
        sections = source.components(separatedBy: "\n\n").map { group in
            group.split(separator: "\n").compactMap { line in
                let values = line.split(separator: " ").map(String.init)
                guard let base = values.first, supports(base) else { return nil }
                return EmojiFamily(base, variants: values.dropFirst().filter(supports))
            }
        }
    }

    // Shape the sequence as a whole. Checking individual scalars misses unsupported
    // ligatures such as a pair of people with different skin tones.
    static let bundled = Task.detached(priority: .userInitiated) { () -> EmojiCatalog? in
        guard let file = Bundle.main.url(forResource: "Emoji", withExtension: "txt"),
              let source = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        let font = CTFontCreateWithName("AppleColorEmoji" as CFString, 30, nil)
        let attributes = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let catalog = EmojiCatalog(source: source) { text in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            // Apple overlays multiple glyphs in one em for mixed-tone pairs.
            let width = CTLineGetTypographicBounds(line, nil, nil, nil)
            guard abs(width - CTFontGetSize(font)) < 0.5,
                  let runs = CTLineGetGlyphRuns(line) as? [CTRun], runs.count == 1 else { return false }
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(runs[0]))
            CTRunGetGlyphs(runs[0], CFRange(), &glyphs)
            return !glyphs.contains(0)
        }
        guard catalog.sections.count == 9, catalog.sections.allSatisfy({ !$0.isEmpty }) else { return nil }
        return catalog
    }

    func frequent(_ usage: EmojiUsage) -> [EmojiFamily] {
        let bases = usage.ranked
        let wanted = Set(bases + Self.popular)
        let lookup = Dictionary(uniqueKeysWithValues: sections.joined()
            .filter { wanted.contains($0.base) }.map { ($0.base, $0) })
        let defaults = Self.popular.filter { !bases.contains($0) }
        return Array((bases + defaults).compactMap { lookup[$0] }.prefix(30))
    }
}

/// One entry per family. Order breaks frequency ties and bounds retention.
struct EmojiUsage: Codable, Sendable {
    private struct Entry: Codable {
        let base: String
        let choice: String
        let count: Int
    }

    private var entries: [Entry] = []
    private(set) var enabled = true

    var ranked: [String] {
        entries.sorted { $0.count > $1.count }.map(\.base)
    }

    func preferred(_ family: EmojiFamily) -> String {
        guard let choice = entries.first(where: { $0.base == family.base })?.choice,
              family.choices.contains(choice) else { return family.base }
        return choice
    }

    mutating func record(_ choice: String, in family: EmojiFamily) {
        guard enabled, family.choices.contains(choice) else { return }
        var count = 1
        if let index = entries.firstIndex(where: { $0.base == family.base }) {
            count += min(31, entries.remove(at: index).count)
        }
        entries.insert(Entry(base: family.base, choice: choice, count: count), at: 0)
        if entries.count > 30 { entries.removeLast() }
    }

    mutating func clear() { entries.removeAll() }

    mutating func setEnabled(_ value: Bool) {
        enabled = value
        if !enabled { clear() }
    }
}
