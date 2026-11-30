import Foundation
import CoreGraphics

struct CandidateAnchor {
    let rect: CGRect
    let screen: CandidatePlacement.Screen

    init?(_ rawRect: CGRect, screens: [CandidatePlacement.Screen]) {
        guard let rect = CandidatePlacement.normalizedAnchor(rawRect),
              let screen = CandidatePlacement.screen(for: rect, screens: screens) else { return nil }
        self.rect = rect
        self.screen = screen
    }

    static func documentRange(inlineOffset: Int, inlineUTF16Count: Int, marked: NSRange) -> NSRange? {
        guard marked.location >= 0, marked.location != NSNotFound,
              marked.length == inlineUTF16Count, marked.length >= 0,
              marked.location <= Int.max - marked.length,
              inlineOffset >= 0, inlineOffset <= marked.length else { return nil }
        return NSRange(location: marked.location + inlineOffset, length: 0)
    }

    static func acceptsDocumentGeometry(actual: NSRange, requested: NSRange, marked: NSRange) -> Bool {
        guard actual.location == requested.location, actual.location != NSNotFound,
              actual.length >= 0, marked.location >= 0, marked.location != NSNotFound,
              requested.location >= marked.location else { return false }
        let offset = requested.location - marked.location
        return offset <= marked.length && actual.length <= marked.length - offset
    }
}
