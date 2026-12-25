import UIKit

/// Keep geometry for the full list. UIKit requests cells only for the viewport.
@MainActor
final class CandidateLayout: UICollectionViewLayout {
    private final class Divider: UICollectionReusableView {
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .separator
            isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) { nil }
    }

    private var frames: [CGRect] = []
    private var dividers: [CGRect] = []
    private var size = CGSize.zero
    private var titles: [String] = []
    private var widths: [CGFloat] = []
    private var idle = true
    private(set) var font = UIFont.systemFont(ofSize: 19)
    var expanded = false {
        didSet { if oldValue != expanded { invalidateLayout() } }
    }

    override init() {
        super.init()
        register(Divider.self, forDecorationViewOfKind: "divider")
    }

    required init?(coder: NSCoder) { nil }

    func configure(titles: [String], font: UIFont, idle: Bool, notice: Bool) {
        self.titles = titles
        self.font = font
        self.idle = idle
        widths = titles.enumerated().map { index, title in
            // Single ideographs fit the minimum strip width and one grid cell
            // at every supported font size. Avoid shaping hundreds of them.
            if title.unicodeScalars.count == 1, title.unicodeScalars.first?.properties.isIdeographic == true {
                return font.pointSize
            }
            let face = notice && index == 0 ? UIFont.preferredFont(forTextStyle: .subheadline) : font
            return ceil((title as NSString).size(withAttributes: [.font: face]).width)
        }
        invalidateLayout()
    }

    override var collectionViewContentSize: CGSize { size }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        collectionView?.bounds.size != newBounds.size
    }

    override func prepare() {
        super.prepare()
        frames.removeAll(keepingCapacity: true)
        dividers.removeAll(keepingCapacity: true)
        size = .zero
        guard let bounds = collectionView?.bounds, bounds.width > 0, bounds.height > 0 else { return }
        if expanded {
            layoutGrid(width: bounds.width)
        } else {
            var x: CGFloat = 7
            for natural in widths {
                let width = max(44, natural + (idle ? 6 : 10))
                frames.append(CGRect(x: x, y: 0, width: width, height: bounds.height))
                x += width + (idle ? 5 : 9)
            }
            size = CGSize(width: x, height: bounds.height)
        }
    }

    private func layoutGrid(width: CGFloat) {
        let columns = max(1, Int((width / 59).rounded()))
        let cell = width / CGFloat(columns)
        let pixel = 1 / max(1, collectionView?.traitCollection.displayScale ?? 1)
        var column = 0
        var y: CGFloat = 3
        var rowHeight: CGFloat = 45
        for (index, natural) in widths.enumerated() {
            let span = min(columns, max(1, Int(ceil((natural + 16) / cell))))
            if column + span > columns {
                y += rowHeight
                dividers.append(CGRect(x: 0, y: y, width: width, height: pixel))
                column = 0
                rowHeight = 45
            }
            let wraps = natural + 16 > width
            if wraps {
                let label = UILabel()
                label.font = font
                label.text = titles[index]
                label.numberOfLines = 0
                label.lineBreakMode = .byCharWrapping
                let limit = CGSize(width: max(1, width - 12), height: .greatestFiniteMagnitude)
                rowHeight = max(rowHeight, ceil(label.sizeThatFits(limit).height) + 12)
            }
            let frame = CGRect(x: CGFloat(column) * cell, y: y, width: CGFloat(span) * cell, height: rowHeight)
            frames.append(wraps ? frame.insetBy(dx: min(6, width / 2), dy: 0) : frame)
            column += span
        }
        size = CGSize(width: width, height: y + rowHeight)
    }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard frames.indices.contains(indexPath.item) else { return nil }
        let item = UICollectionViewLayoutAttributes(forCellWith: indexPath)
        item.frame = frames[indexPath.item]
        return item
    }

    override func layoutAttributesForDecorationView(ofKind kind: String, at indexPath: IndexPath)
        -> UICollectionViewLayoutAttributes? {
        guard dividers.indices.contains(indexPath.item) else { return nil }
        let divider = UICollectionViewLayoutAttributes(forDecorationViewOfKind: kind, with: indexPath)
        divider.frame = dividers[indexPath.item]
        return divider
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        var result: [UICollectionViewLayoutAttributes] = []
        for (index, frame) in frames.enumerated() where frame.intersects(rect) {
            if let item = layoutAttributesForItem(at: IndexPath(item: index, section: 0)) { result.append(item) }
        }
        for (index, frame) in dividers.enumerated() where frame.intersects(rect) {
            if let divider = layoutAttributesForDecorationView(ofKind: "divider", at: IndexPath(item: index, section: 0)) {
                result.append(divider)
            }
        }
        return result
    }
}
