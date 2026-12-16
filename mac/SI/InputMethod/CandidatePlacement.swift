import Foundation
import CoreGraphics

enum CandidatePlacement {
    static let minimumWidth: CGFloat = 480
    static let lineGap: CGFloat = 5

    struct Screen {
        let frame: CGRect
        let visibleFrame: CGRect
    }

    static func normalizedAnchor(_ rect: CGRect) -> CGRect? {
        // Some unsupported host calls return subnormal positive dimensions.
        // A line must cover at least one screen point to serve as an anchor.
        guard rect != .zero, !rect.isNull, !rect.isInfinite,
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite,
              rect.maxX.isFinite, rect.maxY.isFinite,
              rect.size.width >= 0, rect.size.height >= 1 else { return nil }
        return CGRect(x: rect.minX, y: rect.minY, width: max(1, rect.width), height: rect.height)
    }

    static func screen(for anchor: CGRect, screens: [Screen]) -> Screen? {
        let start = CGPoint(x: anchor.minX, y: anchor.midY)
        let intersecting = screens.filter { !$0.frame.intersection(anchor).isEmpty }
        return intersecting.first { $0.frame.contains(start) } ?? intersecting.first
    }

    // InputMethodKit and AppKit already supply screen points; never apply a Retina scale here.
    static func availableWidth(at anchor: CandidateAnchor) -> CGFloat {
        // Round down the remaining space for NSWindow's screen-point sizing.
        // When it is narrower than the minimum, placement shifts the window left.
        max(minimumWidth, min(anchor.screen.visibleFrame.width,
                   anchor.screen.visibleFrame.maxX - anchor.rect.minX).rounded(.down))
    }

    static func frame(preferredSize: CGSize, anchor: CandidateAnchor) -> CGRect? {
        guard preferredSize.width.isFinite, preferredSize.height.isFinite,
              preferredSize.width > 0, preferredSize.height > 0 else { return nil }
        let available = anchor.screen.visibleFrame
        guard available.width > 0, available.height > 0 else { return nil }
        let size = CGSize(width: max(minimumWidth, min(preferredSize.width, availableWidth(at: anchor))),
                          height: min(preferredSize.height, available.height))
        // Preserve the minimum width by moving the window left at the right edge.
        // A display narrower than the minimum keeps the full width at its left edge.
        let x = min(max(anchor.rect.minX, available.minX), max(available.minX, available.maxX - size.width))
        let below = anchor.rect.minY - lineGap - size.height
        // Prefer below the line, but keep an expanded panel above it when the
        // bottom edge would be clipped by the display or Dock. If neither side
        // fits, keep the full frame within the display's visible vertical bounds.
        let preferredY = below >= available.minY ? below : anchor.rect.maxY + lineGap
        let y = min(max(preferredY, available.minY), available.maxY - size.height)
        return CGRect(x: x, y: y, width: size.width, height: size.height)
    }
}

extension CandidatePlacement {
    static func wordBubble(size: CGSize, card: CGRect, center: CGFloat, visible: CGRect) -> CGRect {
        let width = min(size.width, visible.width)
        let x = min(max(visible.minX, center - width / 2), visible.maxX - width)
        let above = card.maxY + lineGap
        let below = card.minY - lineGap - size.height
        let y = above + size.height <= visible.maxY ? above : max(visible.minY, below)
        return CGRect(x: x, y: y, width: width, height: size.height)
    }
}
