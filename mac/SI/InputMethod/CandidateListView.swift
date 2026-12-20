import AppKit
#if SWIFT_PACKAGE
import SILocalization
#endif

@MainActor
final class CandidateListView: NSView {
    private(set) var rows: [CandidateRowButton] = []
    private(set) var isUpdatingCandidates = false
    let quickCommandButton = NSButton(title: "", target: nil, action: nil)
    var onQuickCommand: (() -> Void)?
    private(set) var quickCommandResult: String?
    private var quickCommandHeight: CGFloat { quickCommandResult == nil ? 0 : rowHeight + 4 }

    func showQuickCommand(_ result: String?, isPassword: Bool = false) {
        quickCommandResult = result
        quickCommandButton.title = result.map { "⇥  " + $0 } ?? ""
        quickCommandButton.setAccessibilityLabel(result)
        let hint = L10n.text(isPassword ? "Press Tab to insert. Auto-save requires a master password." : "Press Tab to insert")
        quickCommandButton.setAccessibilityHelp(hint)
        quickCommandButton.toolTip = isPassword ? hint : nil
        quickCommandButton.isHidden = result == nil
        quickCommandButton.font = style.font
        quickCommandButton.contentTintColor = style.text
        needsLayout = true
        needsDisplay = true
    }

    private var renderedRange = 0..<0
    private(set) var expandButton = NSButton(title: "", target: nil, action: nil)
    private(set) var isExpanded = false
    var onSelect: ((String) -> Void)?
    var onToggleExpansion: (() -> Void)?
    private var style = CandidateStyle()
    private var rowHeight: CGFloat { style.rowHeight }
    private var keyboardLine = 0
    private var columnsPerRow = CandidateSelection.pageSize
    private let measurementRow = CandidateRowButton()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        setAccessibilityLabel(L10n.text("SI candidates"))
        expandButton.isBordered = false
        expandButton.imagePosition = .imageOnly
        expandButton.symbolConfiguration = .init(pointSize: 9, weight: .medium)
        expandButton.contentTintColor = .secondaryLabelColor
        expandButton.target = self
        expandButton.action = #selector(toggleExpansion)
        addSubview(expandButton)
        quickCommandButton.isBordered = false
        quickCommandButton.alignment = .left
        quickCommandButton.target = self
        quickCommandButton.action = #selector(selectQuickCommand)
        quickCommandButton.isHidden = true
        addSubview(quickCommandButton)
    }

    required init?(coder: NSCoder) { nil }

    func applyStyle(_ style: CandidateStyle) {
        self.style = style
        quickCommandButton.font = style.font
        quickCommandButton.contentTintColor = style.text
        measurementRow.applyStyle(style)
        rows.forEach { $0.applyStyle(style) }
        expandButton.contentTintColor = style.secondaryText
        layer?.cornerRadius = cardRadius
        needsLayout = true
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Retain the published card without allowing its obsolete choices to commit.
    /// Custom row labels keep their appearance when their button is disabled.
    func holdForCandidateUpdate() {
        guard !isUpdatingCandidates else { return }
        isUpdatingCandidates = true
        for row in rows { row.isEnabled = false }
        expandButton.isEnabled = false
    }

    func render(_ selection: CandidateSelection) {
        columnsPerRow = selection.visiblePageSize
        let visible = selection.displayedRange
        keyboardLine = (selection.visibleRange.lowerBound - visible.lowerBound) / selection.visiblePageSize
        isExpanded = selection.isExpanded
        layer?.cornerRadius = cardRadius
        let expansionLabel = L10n.text(isExpanded ? "Collapse candidates" : "Expand candidates")
        expandButton.image = NSImage(systemSymbolName: isExpanded ? "chevron.up" : "chevron.down",
                                     accessibilityDescription: expansionLabel)
        expandButton.setAccessibilityLabel(expansionLabel)
        expandButton.setAccessibilityValue(L10n.text(isExpanded ? "Expanded" : "Collapsed"))
        expandButton.toolTip = !isExpanded ? "\(expansionLabel) (↓)" : expansionLabel
        let presented = selection.candidates
        let canReuse = renderedRange == visible && zip(rows, visible).allSatisfy {
            $0.0.candidateID == presented[$0.1].id
        }
        if !canReuse {
            var previousRows = Dictionary(uniqueKeysWithValues: zip(renderedRange, rows))
            rows = visible.map { index in
                if let previous = previousRows[index], previous.candidateID == presented[index].id {
                    previousRows.removeValue(forKey: index)
                    return previous
                }
                let row = CandidateRowButton()
                row.applyStyle(style)
                row.target = self
                row.action = #selector(selectRow(_:))
                addSubview(row)
                return row
            }
            previousRows.values.forEach { $0.removeFromSuperview() }
            renderedRange = visible
        }
        for (number, index) in visible.enumerated() {
            let row = rows[number]
            row.configure(candidate: presented[index], number: index % selection.visiblePageSize + 1,
                          selected: index == selection.selectedIndex, compact: true,
                          keyboardRow: selection.visibleRange.contains(index))
            row.isEnabled = true
            let column = index % selection.visiblePageSize + 1
            if isExpanded {
                row.setAccessibilityHelp(L10n.format("Row %ld, column %ld", index / selection.visiblePageSize + 1, column))
            } else {
                let page = L10n.format("Page %ld of %ld", selection.row + 1, selection.rowCount)
                let cell = L10n.format("Row %ld, column %ld", 1, column)
                row.setAccessibilityHelp("\(page) · \(cell)")
            }
        }
        expandButton.isHidden = rows.isEmpty
        expandButton.isEnabled = !rows.isEmpty
        setAccessibilityChildren((rows as [NSView]) + [expandButton] + (quickCommandResult == nil ? [] : [quickCommandButton]))
        isUpdatingCandidates = false
        needsLayout = true
        needsDisplay = true
    }

    /// Reduce columns before truncating a single oversized candidate. Measure the
    /// same compact buttons and expanded viewport that will actually be displayed.
    func fittingPageSize(for selection: CandidateSelection, maximumWidth: CGFloat) -> Int {
        var measured: [Int: CGFloat] = [:]
        for count in stride(from: CandidateSelection.pageSize, through: 1, by: -1) {
            var trial = selection
            trial.setPageSize(count)
            var widths = Array(repeating: CGFloat(44), count: min(count, trial.displayedRange.count))
            for index in trial.displayedRange {
                let width: CGFloat
                if let cached = measured[index] { width = cached }
                else {
                    measurementRow.configure(candidate: trial.candidates[index], number: index % count + 1,
                                             selected: false, compact: true)
                    width = measurementRow.preferredWidth
                    measured[index] = width
                }
                widths[index % count] = max(widths[index % count], width)
            }
            // Candidate cells plus the existing outer insets and expansion control.
            if widths.reduce(0, +) + 38 <= maximumWidth { return count }
        }
        return 1
    }

    private var cardRadius: CGFloat {
        isExpanded || quickCommandResult != nil ? 12 : (rowHeight + 8) / 2
    }

    var preferredSize: NSSize {
        preferredSize(constrainedTo: .greatestFiniteMagnitude)
    }

    var candidateContentWidth: CGFloat {
        let commandWidth = quickCommandResult == nil ? 0 : quickCommandButton.intrinsicContentSize.width + 24
        return max(naturalColumnWidths.reduce(0, +) + 38, commandWidth)
    }

    func preferredSize(constrainedTo maximumWidth: CGFloat) -> NSSize {
        let naturalWidth = max(CandidatePlacement.minimumWidth, candidateContentWidth)
        let width = min(max(1, maximumWidth), naturalWidth)
        let lines = isExpanded ? max(1, (rows.count + columnsPerRow - 1) / columnsPerRow) : 1
        let contentHeight = CGFloat(lines) * (rowHeight + 4) + 4
        return NSSize(width: width, height: contentHeight + quickCommandHeight)
    }

    private var naturalColumnWidths: [CGFloat] {
        let count = min(rows.count, columnsPerRow)
        var widths = Array(repeating: CGFloat(44), count: count)
        // Every visible row shares its column's widest text, number and source hint.
        for (index, row) in rows.enumerated() {
            widths[index % columnsPerRow] = max(widths[index % columnsPerRow], row.preferredWidth)
        }
        return widths
    }

    private func cellWidths(_ natural: [CGFloat], available: CGFloat) -> [CGFloat] {
        let total = natural.reduce(0, +)
        guard total > available, !natural.isEmpty else { return natural }
        // Keep a number and glyph available before sharing the remaining width.
        let minimum = min(44, available / CGFloat(natural.count))
        let extra = max(0, available - minimum * CGFloat(natural.count))
        let flexible = max(1, total - minimum * CGFloat(natural.count))
        return natural.map { minimum + ($0 - minimum) * extra / flexible }
    }

    private func gridCells(width: CGFloat) -> [(x: CGFloat, width: CGFloat, line: Int)] {
        let available = max(0, width - 38)
        let columns = cellWidths(naturalColumnWidths, available: available)
        var cells: [(x: CGFloat, width: CGFloat, line: Int)] = []
        for start in stride(from: 0, to: rows.count, by: columnsPerRow) {
            var x: CGFloat = 5
            for column in 0..<min(columnsPerRow, rows.count - start) {
                cells.append((x: x, width: columns[column], line: start / columnsPerRow))
                x += columns[column]
            }
        }
        return cells
    }

    override func layout() {
        super.layout()
        if isExpanded {
            for (row, cell) in zip(rows, gridCells(width: bounds.width)) {
                row.frame = NSRect(x: cell.x, y: bounds.height - 4 - rowHeight - CGFloat(cell.line) * (rowHeight + 4),
                                   width: cell.width, height: rowHeight)
            }
        } else {
            let available = max(0, bounds.width - 38)
            var x: CGFloat = 5
            for (row, width) in zip(rows, cellWidths(naturalColumnWidths, available: available)) {
                row.frame = NSRect(x: x, y: quickCommandHeight + (bounds.height - quickCommandHeight - rowHeight) / 2,
                                   width: width, height: rowHeight)
                x += width
            }
        }
        quickCommandButton.frame = NSRect(x: 10, y: 4, width: max(0, bounds.width - 20), height: rowHeight)
        expandButton.frame = NSRect(x: bounds.width - 32, y: bounds.height - rowHeight - 4,
                                   width: 26, height: rowHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        style.background.setFill()
        let radius = cardRadius
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        outline.fill()
        style.outline.setStroke()
        outline.lineWidth = 0.5
        outline.stroke()
        if isExpanded, !rows.isEmpty {
            style.activeRow.setFill()
            let line = NSRect(x: 5, y: bounds.height - 4 - rowHeight - CGFloat(keyboardLine) * (rowHeight + 4),
                              width: max(0, bounds.width - 38), height: rowHeight)
            NSBezierPath(roundedRect: line, xRadius: 8, yRadius: 8).fill()
        }
        if !rows.isEmpty {
            let separator = NSBezierPath()
            separator.move(to: NSPoint(x: bounds.width - 35, y: bounds.height - rowHeight / 2 - 12))
            separator.line(to: NSPoint(x: bounds.width - 35, y: bounds.height - rowHeight / 2 + 4))
            separator.lineWidth = 0.5
            separator.stroke()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        // Candidate navigation is driven by keys and clicks.
    }

    @objc private func selectRow(_ sender: CandidateRowButton) {
        guard !isUpdatingCandidates, sender.isEnabled, rows.contains(where: { $0 === sender }) else { return }
        onSelect?(sender.candidateID)
    }
    @objc private func selectQuickCommand() { if quickCommandResult != nil { onQuickCommand?() } }
    @objc private func toggleExpansion() { if !isUpdatingCandidates, expandButton.isEnabled { onToggleExpansion?() } }
}
