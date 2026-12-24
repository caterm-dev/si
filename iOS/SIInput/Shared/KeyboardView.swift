import UIKit
import SICore

private final class CharacterKey: UIButton {
    var showsPressColor = true

    // UIKit also dims filled buttons when highlighted, even with unchanged colors.
    override var isHighlighted: Bool {
        get { super.isHighlighted }
        set { super.isHighlighted = showsPressColor && newValue }
    }
}

/// Shared by the keyboard extension and the containing app's typing demo.
@MainActor
final class KeyboardView: UIView {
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

    static func height(compact: Bool) -> CGFloat { compact ? 208 : 264 }

    let session = KeyboardSession()
    var displaySpelling: ((KeyboardSpelling) -> Void)?
    lazy var bar = CandidateBar(session: session)
    private var repeatTask: Task<Void, Never>?
    private var repeated = false
    private var strings = KeyboardStrings(.system)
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
        session.apply(profile, memory: memory)
        if languageChanged {
            strings = KeyboardStrings(profile.displayLanguage)
            bar.strings = strings
            showStatus()
            refreshReturnKey()
            refreshKeys()
            updateComposition()
        }
        CandidateEngine.prepareRankingModel(enabled: profile.ranking)
    }

    func reset() {
        hidePreview()
        repeatTask?.cancel()
        session.reset()
        shifted = false
        page = .letters
        refreshKeys()
    }

    let globe = UIButton(type: .custom)

    private enum Page {
        case letters, numbers, symbols, emoji

        var rows: [String] {
            switch self {
            case .letters: ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
            case .numbers: ["1234567890", "-/:;()$&@", ".,?!'\"_"]
            case .symbols: ["[]{}#%^*+=", "\\|~<>`$&@", ".,?!'\"/"]
            case .emoji: ["😀😂🥰😊😎🥹😅🤣🙂😉", "😭🤔😮😴🥳😇🤗😋🙃", "👍🙏👏❤️🔥🎉✨"]
            }
        }
    }

    private var page = Page.letters
    private var shifted = false
    private var characterRows: [[CharacterKey]] = []
    private let preview = UILabel()
    private weak var previewKey: UIButton?
    private var previewDismissal: Task<Void, Never>?
    private let shift = UIButton(type: .custom)
    private let delete = UIButton(type: .custom)
    private let mode = UIButton(type: .custom)
    private let emoji = UIButton(type: .custom)
    private let space = UIButton(type: .custom)
    private let enter = UIButton(type: .custom)
    private let watermark = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Self.background
        layer.cornerCurve = .continuous
        layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        layer.cornerRadius = 27
        addSubview(bar)
        session.didChange = { [weak self] in self?.updateComposition() }
        showStatus()
        Task { [weak self] in
            let ready = await CandidateEngine.prepareResources()
            guard let self else { return }
            self.resourceStatus = ready ? nil : "Dictionary unavailable · literal input"
            self.showStatus()
            CandidateEngine.prepareRankingModel(enabled: self.session.profile.ranking)
        }
        for row in page.rows {
            let buttons = row.map { _ in
                let button = CharacterKey(type: .custom)
                prepare(button, action: #selector(typeCharacter(_:)))
                button.addTarget(self, action: #selector(showPreview(_:)), for: [.touchDown, .touchDragEnter])
                button.addTarget(self, action: #selector(cancelPreview(_:)), for: [.touchDragExit, .touchCancel, .touchUpOutside])
                return button
            }
            characterRows.append(buttons)
        }
        prepare(shift, action: #selector(toggleShift))
        prepare(delete, action: #selector(erase))
        delete.addTarget(self, action: #selector(startRepeat), for: .touchDown)
        delete.addTarget(self, action: #selector(stopRepeat), for: [.touchCancel, .touchDragExit, .touchUpOutside])
        prepare(mode, action: #selector(toggleMode))
        prepare(emoji, action: #selector(toggleEmoji))
        prepare(space, action: #selector(insertSpace))
        prepare(enter, action: #selector(insertReturn))
        prepare(globe, action: nil)
        globe.isHidden = true
        globe.configuration?.image = UIImage(systemName: "globe")
        delete.configuration?.image = UIImage(systemName: "delete.left")
        watermark.text = "SI"
        watermark.font = .systemFont(ofSize: 12)
        watermark.textColor = .tertiaryLabel
        watermark.isAccessibilityElement = false
        space.addSubview(watermark)
        preview.isHidden = true
        preview.isUserInteractionEnabled = false
        preview.isAccessibilityElement = false
        preview.textAlignment = .center
        preview.font = .systemFont(ofSize: 34, weight: .medium)
        preview.textColor = .black
        preview.backgroundColor = .white
        preview.layer.borderWidth = 1
        preview.layer.borderColor = UIColor.black.withAlphaComponent(0.18).cgColor
        preview.layer.cornerRadius = 13
        preview.layer.cornerCurve = .continuous
        preview.clipsToBounds = true
        addSubview(preview)
        refreshReturnKey()
        refreshKeys()
        updateComposition()
    }

    required init?(coder: NSCoder) { nil }

    private func prepare(_ key: UIButton, action: Selector?) {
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
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = UIFont.systemFont(ofSize: fontSize)
            return result
        }
        key.configuration = config
        key.configurationUpdateHandler = { [weak self] button in
            guard let self, var config = button.configuration else { return }
            let actionKey = button === self.enter && self.returnKeyType != .default
            if button.isHighlighted {
                config.baseBackgroundColor = actionKey ? .label : Self.pressedColor
                config.baseForegroundColor = .systemBackground
            } else {
                config.baseBackgroundColor = actionKey ? .systemBlue : Self.keyColor
                config.baseForegroundColor = actionKey ? .white : .label
            }
            button.configuration = config
        }
        if special || key === space {
            key.addTarget(self, action: #selector(hidePreview), for: .touchDown)
        }
        if let action { key.addTarget(self, action: action, for: .touchUpInside) }
        addSubview(key)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let barHeight = min(48, bounds.height * 0.21)
        let area = bounds.inset(by: UIEdgeInsets(top: barHeight, left: 3.5, bottom: 0, right: 3.5))
        let unit = area.width / 10
        let height = area.height / 4
        let expanded = bar.expanded
        bar.frame = expanded ? bounds : CGRect(x: 0, y: 0, width: bounds.width, height: barHeight)
        for key in [shift, delete, mode, emoji, space, enter] { key.isHidden = expanded }
        for (index, buttons) in characterRows.enumerated() {
            let start = area.midX - CGFloat(buttons.count) * unit / 2
            for (column, button) in buttons.enumerated() {
                button.isHidden = expanded
                button.frame = CGRect(x: start + CGFloat(column) * unit, y: area.minY + CGFloat(index) * height,
                                      width: unit, height: height)
            }
        }
        if expanded {
            hidePreview()
            // Keep a required input-mode switch in the gutter below the chevron.
            globe.frame = CGRect(x: bounds.maxX - 44, y: bounds.maxY - 44, width: 44, height: 44)
            return
        }
        let third = area.minY + 2 * height
        let side = unit * 1.30
        shift.frame = CGRect(x: area.minX, y: third, width: side, height: height)
        delete.frame = CGRect(x: area.maxX - side, y: third, width: side, height: height)
        let bottom = area.minY + 3 * height
        let small = 1.25 * unit
        mode.frame = CGRect(x: area.minX, y: bottom, width: small, height: height)
        emoji.frame = CGRect(x: mode.frame.maxX, y: bottom, width: small, height: height)
        let left = emoji.frame.maxX
        globe.frame = CGRect(x: left, y: bottom, width: small, height: height)
        enter.frame = CGRect(x: area.maxX - 2 * small, y: bottom, width: 2 * small, height: height)
        let start = globe.isHidden ? left : globe.frame.maxX
        space.frame = CGRect(x: start, y: bottom, width: enter.frame.minX - start, height: height)
        watermark.frame = CGRect(x: space.bounds.width - 23, y: height - 24, width: 18, height: 16)
        if let previewKey { positionPreview(above: previewKey) }
    }

    private func updateComposition() {
        bar.update()
        let input = session.input
        let spelling = input.buffer
        let marked = session.spelling
        displaySpelling?(marked)
        let caret = marked.afterCaret.isEmpty ? "" : "│"
        space.configuration?.title = displaySpelling == nil ? marked.beforeCaret + caret + marked.afterCaret : nil
        space.titleLabel?.lineBreakMode = .byTruncatingHead
        watermark.isHidden = displaySpelling == nil && !spelling.isEmpty
        space.accessibilityLabel = spelling.isEmpty ? strings.text("Space")
            : strings.format("Accept first candidate, %@", spelling)
        enter.accessibilityHint = spelling.isEmpty ? nil : strings.text("Insert original spelling")
        space.menu = spelling.isEmpty ? nil : editingMenu()
    }

    private func editingMenu() -> UIMenu {
        let moveLeft = UIAction(title: strings.text("Move left"), image: UIImage(systemName: "chevron.left"),
                                attributes: session.input.cursor == 0 ? .disabled : []) { [weak session] _ in
            session?.move(by: -1)
        }
        let moveRight = UIAction(title: strings.text("Move right"), image: UIImage(systemName: "chevron.right"),
                                 attributes: session.input.cursor == session.input.buffer.count ? .disabled : []) { [weak session] _ in
            session?.move(by: 1)
        }
        let cancel = UIAction(title: strings.text("Cancel composition"), image: UIImage(systemName: "xmark")) { [weak session] _ in
            session?.reset()
            session?.refreshSuggestions()
        }
        return UIMenu(children: [moveLeft, moveRight, cancel])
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
        for (row, buttons) in zip(page.rows, characterRows) {
            for (letter, button) in zip(row, buttons) {
                button.showsPressColor = page != .letters
                button.configuration?.title = shifted ? letter.uppercased() : String(letter)
            }
        }
        globe.accessibilityLabel = strings.text("Next keyboard")
        delete.accessibilityLabel = strings.text("Delete")
        mode.configuration?.title = page == .letters ? "123" : "ABC"
        emoji.configuration?.image = page == .emoji ? nil : UIImage(systemName: "face.smiling")
        emoji.configuration?.title = page == .emoji ? "#+=" : nil
        emoji.accessibilityLabel = strings.text(page == .emoji ? "More symbols" : "Emoji")
        shift.isSelected = shifted
        shift.accessibilityLabel = strings.text(page == .letters ? "Shift" : (page == .numbers ? "More symbols" : "Numbers"))
        shift.configuration?.image = page == .letters ? UIImage(systemName: shifted ? "shift.fill" : "shift") : nil
        shift.configuration?.title = page == .letters ? nil : (page == .numbers ? "#+=" : "123")
    }

    private func positionPreview(above key: UIButton) {
        let width = min(72, max(54, key.bounds.width + 16))
        let height = min(48, key.bounds.height + 2)
        let x = min(max(10, key.center.x - width / 2), bounds.width - width - 10)
        preview.frame = CGRect(x: x, y: max(3, key.frame.minY - height), width: width, height: height)
    }

    @objc private func showPreview(_ key: UIButton) {
        previewDismissal?.cancel()
        previewKey = key
        preview.text = key.configuration?.title
        positionPreview(above: key)
        preview.isHidden = false
    }

    @objc private func hidePreview() {
        previewDismissal?.cancel()
        previewKey = nil
        preview.isHidden = true
        preview.text = nil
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
        guard let text = key.configuration?.title else { return }
        session.type(text)
        if shifted { toggleShift() }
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
        page = page == .letters ? .numbers : .letters
        shifted = false
        refreshKeys()
    }

    @objc private func toggleEmoji() {
        page = page == .emoji ? .symbols : .emoji
        shifted = false
        refreshKeys()
    }

    @objc private func startRepeat() {
        repeatTask?.cancel()
        repeated = false
        repeatTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(420))
            while !Task.isCancelled, self?.window != nil {
                self?.repeated = true
                self?.session.backspace()
                try? await Task.sleep(for: .milliseconds(85))
            }
        }
    }

    @objc private func stopRepeat() { repeatTask?.cancel() }

    @objc private func erase() {
        stopRepeat()
        if !repeated { session.backspace() }
        repeated = false
    }

    @objc private func insertSpace() { session.type(" ") }
    @objc private func insertReturn() { session.type("\n") }
}
