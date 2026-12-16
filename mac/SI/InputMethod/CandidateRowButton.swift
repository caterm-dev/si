import AppKit
#if SWIFT_PACKAGE
import SICore
import SILocalization
#endif

@MainActor
final class CandidateRowButton: NSButton {
    let numberLabel = NSTextField(labelWithString: "")
    let candidateLabel = NSTextField(labelWithString: "")
    let detailLabel = CandidateBadgeLabel(labelWithString: "")
    let sourceIndicator = NSImageView()
    private(set) var candidateID = ""
    private(set) var isCurrent = false
    private(set) var isCompact = false
    private(set) var isKeyboardRow = true
    private var configuredCandidate: InputCandidate?
    private var configuredBundleURL: URL?
    private var usesBadge = false
    private var hasSourceIndicator = false
    private var style = CandidateStyle()
    private var wordEdit: WordEditing?
    private var wordRects: [(Range<Int>, CGRect)] = []
    var onWord: ((UUID, Range<Int>) -> Void)?

    func endWordEditing() {
        guard wordEdit != nil else { return }
        wordEdit = nil
        wordRects = []
        onWord = nil
        if let candidate = configuredCandidate { candidateLabel.stringValue = candidate.text }
        updateColors()
    }

    /// The existing row keeps its number, identity and position. Only its text
    /// receives a transient selection, using the same candidate font and palette.
    func showWordEditing(_ edit: WordEditing) -> CGRect {
        wordEdit = edit
        candidateLabel.stringValue = edit.text
        layoutSubtreeIfNeeded()
        let font = style.font
        func width(_ value: String) -> CGFloat { (value as NSString).size(withAttributes: [.font: font]).width }
        let text = edit.text
        let before = width(String(edit.characters.prefix(edit.range.lowerBound)))
        let selectedWidth = width(String(edit.characters[edit.range]))
        let available = max(1, candidateLabel.bounds.width - 4)
        // Scroll the text inside this row when the active word would be truncated.
        var first = 0
        var offset: CGFloat = 0
        while first < edit.range.lowerBound && before + selectedWidth - offset > available {
            offset += width(String(edit.characters[first]))
            first += 1
        }
        let shown = String(text.dropFirst(first))
        let foreground = isCurrent ? style.selectionText : style.text
        let attributed = NSMutableAttributedString(string: shown, attributes: [.font: font, .foregroundColor: foreground])
        for block in edit.blocks where block.lowerBound >= first && edit.confirmed(block) {
            let start = String(edit.characters[first..<block.lowerBound]).utf16.count
            let count = String(edit.characters[block]).utf16.count
            attributed.addAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue, .underlineColor: foreground],
                                     range: NSRange(location: start, length: count))
        }
        let prefix = String(edit.characters[first..<edit.range.lowerBound])
        let selected = String(edit.characters[edit.range])
        attributed.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue,
                                  .underlineColor: foreground,
                                  .backgroundColor: foreground.withAlphaComponent(0.18)],
                                 range: NSRange(location: prefix.utf16.count, length: selected.utf16.count))
        candidateLabel.attributedStringValue = attributed
        wordRects = edit.blocks.filter { $0.lowerBound >= first }.map { block in
            let left = width(String(edit.characters[first..<block.lowerBound]))
            return (block, CGRect(x: candidateLabel.frame.minX + 2 + left, y: candidateLabel.frame.minY,
                                  width: width(String(edit.characters[block])), height: candidateLabel.frame.height))
        }
        return CGRect(x: candidateLabel.frame.minX + 2 + before - offset, y: candidateLabel.frame.minY,
                      width: min(selectedWidth, available), height: candidateLabel.frame.height)
    }

    override func mouseDown(with event: NSEvent) {
        if let edit = wordEdit {
            let point = convert(event.locationInWindow, from: nil)
            if let block = wordRects.first(where: { $0.1.contains(point) })?.0 { onWord?(edit.revision, block) }
            return
        }
        super.mouseDown(with: event)
    }


    override var acceptsFirstResponder: Bool { false }

    init() {
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryChange)
        numberLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
        candidateLabel.font = .systemFont(ofSize: 15)
        detailLabel.font = .systemFont(ofSize: 9)
        for label in [numberLabel, candidateLabel, detailLabel] {
            label.lineBreakMode = .byTruncatingTail
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        sourceIndicator.symbolConfiguration = .init(pointSize: 8, weight: .medium)
        sourceIndicator.setAccessibilityElement(false)
        addSubview(sourceIndicator)
    }

    required init?(coder: NSCoder) { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func configure(candidate: InputCandidate, number: Int, selected: Bool, compact: Bool = false,
                   keyboardRow: Bool = true, bundle: Bundle = L10n.interfaceBundle) {
        endWordEditing()
        if let previous = configuredCandidate, previous == candidate,
           configuredBundleURL == bundle.bundleURL,
           previous.text.utf8.elementsEqual(candidate.text.utf8),
           numberLabel.stringValue == String(number), isCurrent == selected, isCompact == compact,
           isKeyboardRow == keyboardRow { return }
        configuredCandidate = candidate
        configuredBundleURL = bundle.bundleURL
        candidateID = candidate.id
        isCurrent = selected
        isCompact = compact
        isKeyboardRow = keyboardRow
        numberLabel.stringValue = String(number)
        candidateLabel.stringValue = candidate.text
        // Punctuation needs a visible language hint even in the compact strip.
        let showsPunctuation = candidate.isPunctuation
        usesBadge = showsPunctuation
        var details: [String] = []
        if let language = candidate.punctuationLanguage { details.append(language == .english ? "E" : "C") }
        else if candidate.isApplicationVocabulary { details.append(L10n.text("Personal Learning", bundle: bundle)) }
        else if candidate.isLiteral { details.append(usesBadge ? "A" : L10n.text("As Typed", bundle: bundle)) }
        else if candidate.isPinyinCorrection { details.append(L10n.text("Spelling correction", bundle: bundle)) }
        else if candidate.isUserPhrase { details.append(L10n.text("Personal", bundle: bundle)) }
        else if candidate.hasLiteralSegments { details.append(L10n.text("Typed text", bundle: bundle)) }
        detailLabel.stringValue = details.joined(separator: " · ")
        detailLabel.isHidden = details.isEmpty || (compact && !showsPunctuation)
        detailLabel.centersBadgeGlyph = usesBadge
        detailLabel.font = .systemFont(ofSize: usesBadge ? 8 : 9, weight: usesBadge ? .medium : .regular)
        candidateLabel.alignment = .left
        detailLabel.alignment = usesBadge ? .center : .left
        let symbol: String?
        if candidate.isApplicationVocabulary { symbol = "book.closed" }
        else if candidate.isPinyinCorrection { symbol = "pencil" }
        else if candidate.isLiteral { symbol = "textformat" }
        else if candidate.isUserPhrase { symbol = "pin.fill" }
        else { symbol = nil }
        sourceIndicator.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        hasSourceIndicator = compact && symbol != nil && detailLabel.isHidden
        sourceIndicator.isHidden = !hasSourceIndicator
        let description = CandidateDescription.label(for: candidate, bundle: bundle)
        toolTip = "\(candidate.text) — \(description)"
        setAccessibilityLabel("\(number), \(candidate.text), \(description)")
        setAccessibilityValue(selected ? L10n.text("Selected", bundle: bundle) : "")
        updateColors()
        needsLayout = true
        needsDisplay = true
    }

    func applyStyle(_ style: CandidateStyle) {
        self.style = style
        candidateLabel.font = style.font
        updateColors()
        needsLayout = true
        needsDisplay = true
    }

    private func updateColors() {
        candidateLabel.textColor = isCurrent ? style.selectionText : style.text
        numberLabel.textColor = isCurrent ? style.selectionText : style.secondaryText
        numberLabel.alphaValue = isKeyboardRow || CandidateStyle.usesHighContrast ? 1 : 0.6
        detailLabel.textColor = isCurrent ? style.selectionText : style.secondaryText
        sourceIndicator.contentTintColor = isCurrent ? style.selectionText : style.indicatorText
        needsLayout = true
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let width = min(bounds.width, preferredWidth)
        let textHeight = max(22, candidateLabel.intrinsicContentSize.height)
        let tight = isCompact && bounds.width < 64
        let textStart: CGFloat = tight ? 19 : 22
        numberLabel.frame = NSRect(x: tight ? 7 : 10, y: (bounds.height - 14) / 2, width: 11, height: 14)
        if usesBadge, !detailLabel.isHidden {
            let badgeWidth = min(punctuationBadgeWidth, max(0, width - 25))
            let textWidth = max(0, min(candidateLabel.intrinsicContentSize.width + 4, width - 35 - badgeWidth))
            candidateLabel.frame = NSRect(x: textStart, y: (bounds.height - textHeight) / 2, width: textWidth, height: textHeight)
            detailLabel.frame = NSRect(x: candidateLabel.frame.maxX + 3, y: (bounds.height - 14) / 2,
                                      width: badgeWidth, height: 14)
            sourceIndicator.frame = .zero
            return
        }
        // Preserve space for a glyph before spending it on a source hint.
        sourceIndicator.isHidden = !hasSourceIndicator || width < 64
        let detailWidth = detailLabel.isHidden ? 0 : min(90, max(0, width - 90), detailLabel.intrinsicContentSize.width + 8)
        let indicatorWidth: CGFloat = sourceIndicator.isHidden ? 0 : 12
        let trailing: CGFloat = detailWidth > 0 ? detailWidth + 20 : indicatorWidth > 0 ? indicatorWidth + 14 : tight ? 6 : 10
        let textWidth = max(0, width - textStart - trailing)
        candidateLabel.frame = NSRect(x: textStart, y: (bounds.height - textHeight) / 2, width: textWidth, height: textHeight)
        detailLabel.frame = NSRect(x: width - detailWidth - 10, y: (bounds.height - 14) / 2,
                                   width: detailWidth, height: 14)
        sourceIndicator.frame = NSRect(x: max(textStart, width - indicatorWidth - 9), y: (bounds.height - 12) / 2,
                                       width: indicatorWidth, height: 12)
    }

    var preferredWidth: CGFloat {
        if wordEdit != nil, let candidate = configuredCandidate {
            let textWidth = (candidate.text as NSString).size(withAttributes: [.font: style.font]).width
            let detailWidth = detailLabel.isHidden ? 0 : min(90, detailLabel.intrinsicContentSize.width + 8) + 10
            return 40 + textWidth + detailWidth + (hasSourceIndicator ? 16 : 0)
        }
        if usesBadge, !detailLabel.isHidden {
            return 39 + candidateLabel.intrinsicContentSize.width + punctuationBadgeWidth
        }
        let detailWidth = detailLabel.isHidden ? 0 : min(90, detailLabel.intrinsicContentSize.width + 8) + 10
        let indicatorWidth: CGFloat = hasSourceIndicator ? 16 : 0
        // Leave room for NSTextField's cell inset as well as glyph measurement.
        return 40 + candidateLabel.intrinsicContentSize.width + detailWidth + indicatorWidth
    }

    private var punctuationBadgeWidth: CGFloat { max(14, detailLabel.intrinsicContentSize.width + 5) }

    override func draw(_ dirtyRect: NSRect) {
        if isCurrent {
            style.selection.setFill()
            let radius: CGFloat = isCompact ? bounds.height / 2 : 8
            let content = NSRect(x: 0, y: 0, width: min(bounds.width, preferredWidth), height: bounds.height)
            let highlight = NSBezierPath(roundedRect: content.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
            highlight.fill()
            if CandidateStyle.usesHighContrast {
                style.selectionText.setStroke()
                highlight.lineWidth = 1
                highlight.stroke()
            }
        }
        if usesBadge, !detailLabel.isHidden {
            let badge = NSBezierPath(roundedRect: detailLabel.frame, xRadius: 4, yRadius: 4)
            let badgeColor = isCurrent ? style.selectionText : style.text
            badgeColor.withAlphaComponent(CandidateStyle.usesHighContrast ? 0.15 : 0.07).setFill()
            badge.fill()
            if CandidateStyle.usesHighContrast {
                (isCurrent ? style.selectionText : style.secondaryText).setStroke()
                badge.lineWidth = 0.5
                badge.stroke()
            }
        }
    }

    // Labels must not take mouse events away from the row's button action.
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }
}
