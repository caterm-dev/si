import UIKit
import SICore

private final class KeyPreview: UIView {
    private let label = UILabel()
    private let pointer = UIView()

    init(accent: UIColor) {
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.shadowOpacity = 0.24
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: 2)

        let fill = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(white: 0.23, alpha: 1) : .white
        }
        pointer.backgroundColor = fill
        pointer.bounds.size = CGSize(width: 12, height: 12)
        pointer.layer.cornerRadius = 3
        pointer.transform = CGAffineTransform(rotationAngle: .pi / 4)
        addSubview(pointer)
        label.backgroundColor = fill
        label.textColor = accent
        label.textAlignment = .center
        label.layer.cornerRadius = 14
        label.layer.cornerCurve = .continuous
        label.clipsToBounds = true
        addSubview(label)
    }

    required init?(coder: NSCoder) { nil }

    func position(above key: UIButton, in keyboard: CGRect) {
        let width = min(72, max(54, key.bounds.width + 16))
        let height = max(0, min(48, key.bounds.height + 2, key.frame.minY - 5))
        let x = min(max(8, key.center.x - width / 2), keyboard.width - width - 8)
        frame = CGRect(x: x, y: key.frame.minY - height - 2, width: width, height: height)
        label.frame = bounds
        label.font = .systemFont(ofSize: min(34, height * 0.75), weight: .medium)
        // At the edges the bubble shifts inward, but its tip still marks the key.
        pointer.center = CGPoint(x: key.center.x - x, y: height - 2)
    }

    func show(_ title: String?) {
        label.text = title
        isHidden = false
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        let lift = CABasicAnimation(keyPath: "transform")
        lift.fromValue = CATransform3DMakeAffineTransform(
            CGAffineTransform(translationX: 0, y: 5).scaledBy(x: 0.85, y: 0.85)
        )
        lift.duration = 0.075
        lift.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(lift, forKey: "lift")
    }

    func hide() {
        layer.removeAnimation(forKey: "lift")
        isHidden = true
        label.text = nil
    }
}

/// Shared by the keyboard extension and the containing app's typing demo.
@MainActor
final class KeyboardView: UIView, UIGestureRecognizerDelegate {
    static let background = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1)
            : UIColor(red: 0.88, green: 0.884, blue: 0.912, alpha: 1)
    }
    static let keyColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(white: 0.32, alpha: 1) : .white
    }
    private static let pressedColor = UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red: 0.54, green: 0.79, blue: 1, alpha: 1)
            : UIColor(red: 0, green: 0.34, blue: 0.74, alpha: 1)
    }

    static func height(compact: Bool, layout: KeyboardLayout = .standard) -> CGFloat {
        compact ? 208 : (layout == .standard ? 280 : 264)
    }

    let session = KeyboardSession()
    var displaySpelling: ((KeyboardSpelling) -> Void)?
    var didTypeLetterGroup: ((String) -> Void)?
    var didEraseKey: (() -> Void)?
    var emojiUsage: () -> EmojiUsage? = { nil }
    var saveEmojiUsage: (EmojiUsage) -> Void = { _ in }
    var allowsKeyFeedback: () -> Bool = { true }
    private var emojiPanel: EmojiPanel?
    lazy var bar = CandidateBar(session: session)
    private var repeatTask: Task<Void, Never>?
    private var repeated = false
    private var strings = KeyboardStrings(.system)
    private var keyFeedback: UIImpactFeedbackGenerator?
    private var resourceStatus: String? = "Loading SI…"
    var profileError: String? { didSet { showStatus() } }
    var learningError: String? { didSet { showStatus() } }
    var returnKeyType: UIReturnKeyType = .default {
        didSet { if oldValue != returnKeyType { refreshReturnKey() } }
    }

    private func showStatus() {
        bar.message = (resourceStatus ?? profileError ?? learningError).map(strings.text)
    }

    func apply(_ profile: KeyboardProfile, memory: ApplicationMemorySnapshot = .empty) {
        switch profile.theme {
        case .system: overrideUserInterfaceStyle = .unspecified
        case .light: overrideUserInterfaceStyle = .light
        case .dark: overrideUserInterfaceStyle = .dark
        }
        let languageChanged = session.profile.displayLanguage != profile.displayLanguage
        if session.profile.keyHaptics != profile.keyHaptics {
            if let keyFeedback { removeInteraction(keyFeedback) }
            let style: UIImpactFeedbackGenerator.FeedbackStyle?
            switch profile.keyHaptics {
            case .off: style = nil
            case .light: style = .light
            case .medium: style = .medium
            case .strong: style = .heavy
            }
            keyFeedback = style.map { UIImpactFeedbackGenerator(style: $0, view: self) }
        }
        session.apply(profile, memory: memory)
        refreshPunctuationKey()
        if languageChanged {
            strings = KeyboardStrings(profile.displayLanguage)
            bar.strings = strings
            emojiPanel?.strings = strings
            showStatus()
            refreshReturnKey()
            refreshKeys()
            updateComposition()
        }
        CandidateEngine.prepareRankingModel(enabled: profile.ranking)
    }

    func reset() {
        hidePreview()
        for key in characterRows.flatMap({ $0 }) + [shift, delete, mode, emoji, enter] {
            key.cancelTracking(with: nil)
        }
        spaceHold.isEnabled = false
        spaceHold.isEnabled = true
        space.cancelTracking(with: nil)
        punctuationKey.cancelTracking(with: nil)
        endSpaceDrag()
        cancelDeleteHold()
        session.reset()
        shifted = false
        page = .letters
        refreshKeys()
    }

    let globe = UIButton(type: .custom)

    private enum Page {
        case letters, numbers, symbols, emoji

        func rows(symbols: KeyboardSymbols) -> [[String]] {
            switch self {
            case .letters: KeyboardLayout.standard.rows
            case .numbers: symbols.numberRows
            case .symbols: symbols.symbolRows
            case .emoji: []
            }
        }
    }

    private var page = Page.letters {
        didSet {
            guard page != oldValue else { return }
            emojiPanel?.removeFromSuperview()
            emojiPanel = nil
            if page == .emoji {
                let panel = EmojiPanel(strings: strings, usage: emojiUsage(), save: saveEmojiUsage) { [weak self] text in
                    guard let self, self.page == .emoji, self.session.validDocument() else { return false }
                    self.playKeyFeedback()
                    self.session.type(text, isEmoji: true)
                    return true
                }
                insertSubview(panel, belowSubview: delete)
                emojiPanel = panel
            }
            setNeedsLayout()
        }
    }
    private var symbols = KeyboardSymbols.chinese
    private var shifted = false
    private var characterRows: [[UIButton]] = []
    private var keyGroups: [ObjectIdentifier: String] = [:]
    private var groupCaps: [ObjectIdentifier: GroupedKeyCaps] = [:]
    private var renderedLayout = KeyboardLayout.standard
    private var menuRevision = UUID()
    private let preview = KeyPreview(accent: KeyboardView.pressedColor)
    private weak var previewKey: UIButton? {
        didSet {
            oldValue?.setNeedsUpdateConfiguration()
            previewKey?.setNeedsUpdateConfiguration()
        }
    }
    private var previewDismissal: Task<Void, Never>?
    private let shift = UIButton(type: .custom)
    private let delete = UIButton(type: .custom)
    private let deleteHold = UILongPressGestureRecognizer()
    private let mode = UIButton(type: .custom)
    private let emoji = UIButton(type: .custom)
    private let space = UIButton(type: .custom)
    private let punctuationKey = PunctuationKey()
    private let spaceHold = UILongPressGestureRecognizer()
    private var spaceDrag: SpaceDrag?
    var isMovingCaret: Bool { spaceDrag != nil }
    private let enter = UIButton(type: .custom)
    private let watermark = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.background
        layer.cornerCurve = .continuous
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer.cornerRadius = 27
        addSubview(bar)
        bar.keyFeedback = { [weak self] in self?.playKeyFeedback() }
        session.didChange = { [weak self] in self?.updateComposition() }
        showStatus()
        Task { [weak self] in
            let ready = await CandidateEngine.prepareResources()
            guard let self else { return }
            self.resourceStatus = ready ? nil : "Dictionary unavailable · literal input"
            self.showStatus()
            CandidateEngine.prepareRankingModel(enabled: self.session.profile.ranking)
        }
        for index in 0..<3 {
            let capacity = [Page.letters, .numbers, .symbols]
                .map { $0.rows(symbols: symbols)[index].count }.max() ?? 0
            let buttons = (0..<capacity).map { _ in
                let button = UIButton(type: .custom)
                prepare(button, action: #selector(typeCharacter(_:)), characterKey: true)
                button.addTarget(self, action: #selector(showPreview(_:)), for: [.touchDown, .touchDragEnter])
                button.addTarget(self, action: #selector(cancelPreview(_:)), for: [.touchDragExit, .touchCancel, .touchUpOutside])
                return button
            }
            characterRows.append(buttons)
        }
        prepare(shift, action: #selector(pressShift))
        prepare(delete, action: #selector(erase))
        delete.addTarget(self, action: #selector(beginDelete), for: .touchDown)
        delete.addTarget(self, action: #selector(stopRepeat), for: .touchDragExit)
        delete.addTarget(self, action: #selector(cancelDelete), for: [.touchCancel, .touchUpOutside])
        deleteHold.minimumPressDuration = 0.42
        deleteHold.allowableMovement = .greatestFiniteMagnitude
        // Recognizing a hold must leave ordinary button tracking and highlighting intact.
        deleteHold.cancelsTouchesInView = false
        deleteHold.delaysTouchesBegan = false
        deleteHold.delaysTouchesEnded = false
        deleteHold.addTarget(self, action: #selector(holdDelete(_:)))
        delete.addGestureRecognizer(deleteHold)
        prepare(mode, action: #selector(toggleMode))
        prepare(emoji, action: #selector(toggleEmoji))
        prepare(space, action: #selector(insertSpace))
        prepare(punctuationKey, action: nil)
        punctuationKey.configuration?.contentInsets.top = 9
        punctuationKey.insert = { [weak self] text in self?.typeKey(text) }
        punctuationKey.preview = { [weak self] text in
            guard let self else { return }
            guard let text else {
                if self.previewKey === self.punctuationKey { self.hidePreview() }
                return
            }
            self.previewDismissal?.cancel()
            self.previewKey = self.punctuationKey
            self.preview.position(above: self.punctuationKey, in: self.bounds)
            self.preview.show(text)
        }
        spaceHold.minimumPressDuration = 0.35
        spaceHold.cancelsTouchesInView = true
        spaceHold.addTarget(self, action: #selector(dragSpace(_:)))
        spaceHold.delegate = self
        addGestureRecognizer(spaceHold)
        prepare(enter, action: #selector(insertReturn))
        prepare(globe, action: nil)
        globe.addTarget(self, action: #selector(playKeyFeedback), for: .touchUpInside)
        globe.isHidden = true
        globe.configuration?.image = UIImage(systemName: "globe")
        delete.configuration?.image = UIImage(systemName: "delete.left")
        watermark.text = "SI"
        watermark.font = .systemFont(ofSize: 12)
        watermark.textColor = .tertiaryLabel
        watermark.isAccessibilityElement = false
        space.addSubview(watermark)
        addSubview(preview)
        refreshReturnKey()
        refreshKeys()
        updateComposition()
    }

    required init?(coder: NSCoder) { nil }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            delete.cancelTracking(with: nil)
            cancelDeleteHold()
        }
    }

    private func prepare(_ key: UIButton, action: Selector?, characterKey: Bool = false) {
        key.accessibilityTraits.insert(.keyboardKey)
        key.titleLabel?.adjustsFontSizeToFitWidth = true
        key.titleLabel?.minimumScaleFactor = 0.7
        let special = [shift, delete, mode, globe, emoji, enter].contains(key)
        let fontSize: CGFloat = key === space ? 16 : special ? 18 : 24
        var config = UIButton.Configuration.filled()
        config.contentInsets = .zero
        config.background.backgroundInsets = .init(top: 5.5, leading: 3, bottom: 5.5, trailing: 3)
        config.background.cornerRadius = 9
        config.cornerStyle = .fixed
        config.baseBackgroundColor = Self.keyColor
        config.baseForegroundColor = .label
        config.preferredSymbolConfigurationForImage = .init(pointSize: 19, weight: .regular)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { [weak self, weak key] attributes in
            var result = attributes
            let letterSize: CGFloat = self?.session.layout == .standard ? 28 : 26
            result.font = UIFont.systemFont(ofSize: characterKey && self?.page == .letters ? letterSize : fontSize)
            // Keep the glyph at full contrast while UIKit dims the pressed background.
            if key?.isHighlighted == true { result.foregroundColor = .systemBackground }
            return result
        }
        key.configuration = config
        key.configurationUpdateHandler = { [weak self] button in
            guard let self, var config = button.configuration else { return }
            let largeKeys = self.session.layout == .standard
            config.background.backgroundInsets = largeKeys
                ? .init(top: 3, leading: 1.5, bottom: 3, trailing: 1.5)
                : .init(top: 5.5, leading: 3, bottom: 5.5, trailing: 3)
            let actionKey = button === self.enter && self.returnKeyType != .default
            if button.isHighlighted || button === self.previewKey {
                config.baseBackgroundColor = actionKey ? .label : Self.pressedColor
                config.baseForegroundColor = .systemBackground
            } else {
                config.baseBackgroundColor = actionKey ? .systemBlue : Self.keyColor
                config.baseForegroundColor = actionKey ? .white : .label
            }
            button.configuration = config
            let id = ObjectIdentifier(button)
            if let letters = self.keyGroups[id] {
                self.groupCaps[id]?.display(letters, highlighted: button.isHighlighted || button === self.previewKey)
            }
        }
        if special || key === space {
            key.addTarget(self, action: #selector(hidePreview), for: .touchDown)
        }
        if let action { key.addTarget(self, action: action, for: .touchUpInside) }
        addSubview(key)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barHeight = min(44, bounds.height * 0.21)
        let margin: CGFloat = session.layout == .standard ? 2 : 3.5
        let area = bounds.inset(by: UIEdgeInsets(top: barHeight, left: margin, bottom: 0, right: margin))
        let unit = area.width / 10
        let height = area.height / 4
        let expanded = bar.expanded
        let showingEmoji = emojiPanel != nil
        bar.isHidden = showingEmoji && session.buffer.isEmpty
        emojiPanel?.isHidden = expanded
        bar.frame = expanded ? bounds : CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        for key in [shift, emoji, space, enter, punctuationKey] {
            key.isHidden = expanded || showingEmoji
            if key.isHidden, let punctuation = key as? PunctuationKey { punctuation.cancelTracking(with: nil) }
        }
        delete.isHidden = expanded
        deleteHold.isEnabled = !expanded
        if expanded {
            delete.cancelTracking(with: nil)
            cancelDelete()
        }
        mode.isHidden = expanded
        for (index, buttons) in characterRows.enumerated() {
            guard !showingEmoji else {
                for button in buttons { button.isHidden = true }
                continue
            }
            let groups = page == .letters ? session.layout.rows[index] : page.rows(symbols: symbols)[index]
            let start = area.midX - CGFloat(groups.count) * unit / 2
            let side = index == 2 ? unit * 1.30 : 0
            var groupedX = area.minX + side
            let groupedUnit = (area.width - 2 * side) / CGFloat(max(1, groups.reduce(0) { $0 + $1.count }))
            for (column, button) in buttons.enumerated() {
                button.isHidden = expanded || showingEmoji || column >= groups.count
                if page == .letters, session.layout == .grouped, column < groups.count {
                    let keyWidth = groupedUnit * CGFloat(groups[column].count)
                    button.frame = CGRect(x: groupedX, y: area.minY + CGFloat(index) * height, width: keyWidth, height: height)
                    groupedX += keyWidth
                } else if page == .letters, session.layout == .standard {
                    let keyWidth = (area.width - 2 * side) / CGFloat(groups.count)
                    button.frame = CGRect(x: area.minX + side + CGFloat(column) * keyWidth,
                                          y: area.minY + CGFloat(index) * height, width: keyWidth, height: height)
                } else {
                    button.frame = CGRect(x: start + CGFloat(column) * unit, y: area.minY + CGFloat(index) * height,
                                          width: unit, height: height)
                }
                groupCaps[ObjectIdentifier(button)]?.frame = button.bounds
            }
        }
        if expanded {
            hidePreview()
            // Keep a required input-mode switch in the gutter below the chevron.
            globe.frame = CGRect(x: bounds.maxX - 44, y: bounds.maxY - 44, width: 44, height: 44)
            return
        }
        if let emojiPanel {
            let top = bar.isHidden ? 0 : barHeight
            emojiPanel.composing = !bar.isHidden
            emojiPanel.hasGlobe = !globe.isHidden
            emojiPanel.frame = CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)
            let key = EmojiPanel.keyWidth
            let bottom = EmojiPanel.bottomHeight
            mode.frame = CGRect(x: 0, y: bounds.height - bottom, width: key, height: bottom)
            globe.frame = mode.frame.offsetBy(dx: key, dy: 0)
            delete.frame = mode.frame.offsetBy(dx: bounds.width - key, dy: 0)
            return
        }
        let third = area.minY + 2 * height
        let side = unit * 1.30
        shift.frame = CGRect(x: area.minX, y: third, width: side, height: height)
        delete.frame = CGRect(x: area.maxX - side, y: third, width: side, height: height)
        let bottom = area.minY + 3 * height
        let small = 1.25 * unit
        mode.frame = CGRect(x: area.minX, y: bottom, width: small, height: height)
        punctuationKey.frame = CGRect(x: mode.frame.maxX, y: bottom, width: unit, height: height)
        let left = punctuationKey.frame.maxX
        globe.frame = CGRect(x: left, y: bottom, width: small, height: height)
        enter.frame = CGRect(x: area.maxX - 2 * small, y: bottom, width: 2 * small, height: height)
        emoji.frame = CGRect(x: enter.frame.minX - unit, y: bottom, width: unit, height: height)
        let start = globe.isHidden ? left : globe.frame.maxX
        space.frame = CGRect(x: start, y: bottom, width: emoji.frame.minX - start, height: height)
        watermark.frame = CGRect(x: space.bounds.width - 23, y: height - 24, width: 18, height: 16)
        if let previewKey { preview.position(above: previewKey, in: bounds) }
    }

    private func updateComposition() {
        if renderedLayout != session.layout {
            hidePreview()
            shifted = false
            refreshKeys()
        }
        bar.update()
        if emojiPanel != nil { setNeedsLayout() }
        let spelling = session.buffer
        displaySpelling?(session.spelling)
        space.accessibilityLabel = spelling.isEmpty ? strings.text("Space")
            : strings.format("Accept first candidate, %@", spelling)
        enter.accessibilityHint = spelling.isEmpty ? nil : strings.text("Insert original spelling")
        space.accessibilityCustomActions = caretActions()
    }

    private func caretActions() -> [UIAccessibilityCustomAction] {
        var actions = [UIAccessibilityCustomAction]()
        for (title, offset) in [("Move left", -1), ("Move right", 1)] {
            actions.append(UIAccessibilityCustomAction(name: strings.text(title)) { [weak session] _ in
                guard let session else { return false }
                session.move(by: offset)
                return true
            })
        }
        if !session.buffer.isEmpty {
            actions.append(UIAccessibilityCustomAction(name: strings.text("Cancel composition")) { [weak session] _ in
                guard let session, !session.buffer.isEmpty else { return false }
                session.cancelComposition()
                return true
            })
        }
        return actions
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        !space.isHidden && space.frame.contains(touch.location(in: self))
    }

    private func displayCaretMovement(_ active: Bool) {
        hidePreview()
        for key in characterRows.flatMap({ $0 }) + [shift, delete, mode, emoji, enter, punctuationKey] {
            key.alpha = active ? 0 : 1
        }
        bar.alpha = active ? 0 : 1
        space.configuration?.image = active ? UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right") : nil
    }

    @objc private func dragSpace(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            spaceDrag = SpaceDrag(start: gesture.location(in: self))
            displayCaretMovement(true)
        case .changed:
            guard let movement = spaceDrag?.steps(to: gesture.location(in: self)) else { return }
            session.move(by: movement.characters)
            session.moveVertically(by: movement.lines)
        default:
            endSpaceDrag()
        }
    }

    private func endSpaceDrag() {
        spaceDrag = nil
        displayCaretMovement(false)
        session.refreshSuggestions()
    }

    private func refreshReturnKey() {
        let icon: String
        let label: String
        switch returnKeyType {
        case .search, .google, .yahoo: (icon, label) = ("magnifyingglass", "Search")
        case .send: (icon, label) = ("arrow.up", "Send")
        case .next: (icon, label) = ("arrow.right.to.line", "Next")
        case .go: (icon, label) = ("arrow.right", "Go")
        case .done: (icon, label) = ("checkmark", "Done")
        default: (icon, label) = ("return", "Return")
        }
        enter.configuration?.image = UIImage(systemName: icon)
        enter.setNeedsUpdateConfiguration()
        enter.accessibilityLabel = strings.text(label)
    }

    private func refreshKeys() {
        menuRevision = UUID()
        let revision = menuRevision
        renderedLayout = session.layout
        let rows = page == .letters ? session.layout.rows : page.rows(symbols: symbols)
        for (row, buttons) in zip(rows, characterRows) {
            for (index, button) in buttons.enumerated() {
                let id = ObjectIdentifier(button)
                let letters = index < row.count ? (shifted ? row[index].uppercased() : row[index]) : ""
                keyGroups[id] = letters
                let grouped = page == .letters && session.layout == .grouped && letters.count > 1
                button.configuration?.title = grouped ? nil : letters
                button.setNeedsUpdateConfiguration()
                groupCaps[id]?.isHidden = !grouped
                if grouped {
                    let caps = groupCaps[id] ?? GroupedKeyCaps()
                    if groupCaps[id] == nil { button.addSubview(caps); groupCaps[id] = caps }
                    caps.isHidden = false
                    caps.frame = button.bounds
                    caps.display(letters, highlighted: button.isHighlighted)
                    button.accessibilityLabel = strings.format("Letters: %@", letters.map(String.init).joined(separator: " "))
                    button.accessibilityHint = strings.text("Tap to match every letter; hold to choose one letter")
                    button.menu = UIMenu(children: letters.map { letter in
                        UIAction(title: String(letter)) { [weak self, weak button] _ in
                            guard let self, let button, !button.isHidden, self.page == .letters,
                                  self.menuRevision == revision,
                                  self.session.layout == .grouped, self.keyGroups[id] == letters,
                                  self.session.validDocument() else { return }
                            self.hidePreview()
                            self.typeKey(String(letter))
                            if self.shifted { self.toggleShift() }
                        }
                    })
                } else {
                    button.menu = nil
                    button.accessibilityLabel = letters
                    button.accessibilityHint = nil
                }
            }
        }
        setNeedsLayout()
        globe.accessibilityLabel = strings.text("Next keyboard")
        delete.accessibilityLabel = strings.text("Delete")
        mode.configuration?.title = page == .letters ? "123" : "ABC"
        let symbolPage = page == .numbers || page == .symbols
        emoji.configuration?.image = symbolPage ? nil : UIImage(systemName: "face.smiling")
        emoji.configuration?.title = symbolPage ? (symbols == .chinese ? "中" : "英") : nil
        emoji.accessibilityLabel = strings.text(symbolPage ? "Switch symbol language" : "Emoji")
        emoji.accessibilityValue = symbolPage ? strings.text(symbols == .chinese ? "Chinese symbols" : "English symbols") : nil
        refreshPunctuationKey()
        shift.isSelected = shifted
        shift.accessibilityLabel = strings.text(page == .letters ? "Shift" : (page == .numbers ? "More symbols" : "Numbers"))
        shift.configuration?.image = page == .letters ? UIImage(systemName: shifted ? "shift.fill" : "shift") : nil
        shift.configuration?.title = page == .letters ? nil : (page == .numbers ? "#+=" : "123")
        for key in [shift, delete, mode, globe, emoji, space, enter, punctuationKey] {
            key.setNeedsUpdateConfiguration()
        }
    }

    private func refreshPunctuationKey() {
        let language: KeyboardSymbols = page == .letters ? .chinese : symbols
        punctuationKey.display(comma: language.comma, period: language.period)
        punctuationKey.accessibilityLabel = strings.text("Comma")
        punctuationKey.accessibilityHint = strings.text("Tap for comma, slide up for period")
        punctuationKey.accessibilityCustomActions = [UIAccessibilityCustomAction(name: strings.text("Insert period")) { [weak punctuationKey] _ in
            guard let punctuationKey, !punctuationKey.isHidden, punctuationKey.isEnabled else { return false }
            punctuationKey.insert?(punctuationKey.period)
            return true
        }]
    }

    @objc private func showPreview(_ key: UIButton) {
        previewDismissal?.cancel()
        previewKey = key
        preview.position(above: key, in: bounds)
        preview.show(keyGroups[ObjectIdentifier(key)] ?? key.configuration?.title)
    }

    @objc private func hidePreview() {
        previewDismissal?.cancel()
        previewKey = nil
        preview.hide()
    }

    @objc private func cancelPreview(_ key: UIButton) {
        if previewKey === key { hidePreview() }
    }

    @objc private func typeCharacter(_ key: UIButton) {
        // Keep a quick tap readable without delaying input or covering the next preview.
        if previewKey === key {
            previewDismissal = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(80)) } catch { return }
                self?.hidePreview()
            }
        }
        guard !key.isHidden, let text = keyGroups[ObjectIdentifier(key)], !text.isEmpty else { return }
        typeKey(text, grouped: page == .letters && session.layout == .grouped && text.count > 1)
        if shifted { toggleShift() }
    }

    private func typeKey(_ text: String, grouped: Bool = false) {
        playKeyFeedback()
        if grouped { session.typeGroup(text) }
        else { session.type(text) }
        if page == .letters, text.allSatisfy({ $0.isASCII && $0.isLetter }) { didTypeLetterGroup?(text) }
        if (page == .numbers || page == .symbols), text.first?.isPunctuation == true {
            hidePreview()
            page = .letters
            shifted = false
            refreshKeys()
        }
    }

    @objc private func playKeyFeedback() {
        guard session.validDocument(), allowsKeyFeedback() else { return }
        keyFeedback?.impactOccurred()
    }

    @objc private func pressShift() {
        playKeyFeedback()
        toggleShift()
    }

    @objc private func toggleShift() {
        switch page {
        case .letters: shifted.toggle()
        case .numbers: page = .symbols
        case .symbols, .emoji: page = .numbers
        }
        refreshKeys()
    }

    @objc private func toggleMode() {
        playKeyFeedback()
        page = page == .letters ? .numbers : .letters
        shifted = false
        refreshKeys()
    }

    @objc private func toggleEmoji() {
        playKeyFeedback()
        hidePreview()
        if page == .numbers || page == .symbols {
            symbols = symbols == .chinese ? .english : .chinese
        } else {
            page = .emoji
            shifted = false
        }
        refreshKeys()
    }

    @objc private func beginDelete() {
        stopRepeat()
        repeated = false
    }

    @objc private func holdDelete(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            guard !delete.isHidden, delete.isEnabled, window != nil,
                  delete.bounds.contains(gesture.location(in: delete)) else {
                stopRepeat()
                return
            }
            startRepeat()
        case .ended:
            stopRepeat()
        default:
            cancelDelete()
        }
    }

    private func startRepeat() {
        guard repeatTask == nil else { return }
        repeated = true
        repeatTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                guard let self, !Task.isCancelled, self.window != nil,
                      !self.delete.isHidden, self.delete.isEnabled else { return }
                self.eraseOnce()
            }
        }
        eraseOnce()
    }

    @objc private func stopRepeat() {
        repeatTask?.cancel()
        repeatTask = nil
    }

    @objc private func cancelDelete() {
        stopRepeat()
        repeated = false
    }

    private func cancelDeleteHold() {
        deleteHold.isEnabled = false
        deleteHold.isEnabled = true
        cancelDelete()
    }

    private func eraseOnce() {
        playKeyFeedback()
        session.backspace()
        didEraseKey?()
    }

    @objc private func erase() {
        stopRepeat()
        if !repeated { eraseOnce() }
        repeated = false
    }

    @objc private func insertSpace() {
        playKeyFeedback()
        session.type(" ")
    }

    @objc private func insertReturn() {
        playKeyFeedback()
        session.type("\n")
    }
}
