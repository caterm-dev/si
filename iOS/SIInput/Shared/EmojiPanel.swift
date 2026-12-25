import UIKit

private final class EmojiCell: UICollectionViewCell {
    let glyph = UILabel()
    private let indicator = UIImageView(image: UIImage(systemName: "triangle.fill"))

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = [.button, .keyboardKey]
        glyph.font = .systemFont(ofSize: 30)
        glyph.textAlignment = .center
        glyph.adjustsFontSizeToFitWidth = true
        contentView.addSubview(glyph)
        indicator.tintColor = .secondaryLabel
        indicator.transform = CGAffineTransform(rotationAngle: .pi / 4)
        contentView.addSubview(indicator)
        contentView.layer.cornerRadius = 9
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        glyph.frame = contentView.bounds.insetBy(dx: 2, dy: 1)
        indicator.bounds.size = CGSize(width: 6, height: 5)
        indicator.center = CGPoint(x: bounds.width - 5, y: bounds.height - 5)
    }

    override var isHighlighted: Bool {
        didSet { contentView.backgroundColor = isHighlighted ? .tertiaryLabel : .clear }
    }

    func display(_ text: String, variants: UIAccessibilityCustomAction?) {
        glyph.text = text
        accessibilityLabel = text
        indicator.isHidden = variants == nil
        accessibilityCustomActions = variants.map { [$0] }
    }
}

/// A continuous, column-major grid. The keyboard owns ABC, globe and backspace.
final class EmojiPanel: UIView, UICollectionViewDataSource, UICollectionViewDelegate, UIGestureRecognizerDelegate {
    private static let categories = [
        ("Frequently used", "clock"), ("Smileys & emotion", "face.smiling"),
        ("People & body", "hand.raised"), ("Animals & nature", "pawprint"),
        ("Food & drink", "fork.knife"), ("Travel & places", "car"),
        ("Activities", "soccerball"), ("Objects", "lightbulb"),
        ("Symbols", "heart"), ("Flags", "flag")
    ]
    private let title = UILabel()
    private let preview = UILabel()
    private let options = UIButton(type: .system)
    private let navigation = UIScrollView()
    private var buttons: [UIButton] = []
    private let flow = UICollectionViewFlowLayout()
    private lazy var grid = UICollectionView(frame: .zero, collectionViewLayout: flow)
    private var sections = [EmojiCatalog.popular.map { EmojiFamily($0) }]
    private var catalog: EmojiCatalog?
    private var selected = 0
    private var picker: EmojiVariants?
    private var usage: EmojiUsage?
    private let save: (EmojiUsage) -> Void
    private let insert: (String) -> Bool
    private var geometry = CGSize.zero
    var hasGlobe = false { didSet { if hasGlobe != oldValue { setNeedsLayout() } } }
    var composing = false { didSet { if composing != oldValue { setNeedsLayout() } } }
    var strings: KeyboardStrings { didSet { localize() } }
    static let keyWidth: CGFloat = 46
    static let bottomHeight: CGFloat = 46

    init(strings: KeyboardStrings, usage: EmojiUsage?, save: @escaping (EmojiUsage) -> Void,
         insert: @escaping (String) -> Bool) {
        self.strings = strings
        self.usage = usage
        self.save = save
        self.insert = insert
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        title.textColor = .secondaryLabel
        title.accessibilityTraits = .header
        addSubview(title)
        options.setImage(UIImage(systemName: "ellipsis.circle"), for: .normal)
        options.tintColor = .secondaryLabel
        options.showsMenuAsPrimaryAction = true
        addSubview(options)

        flow.scrollDirection = .horizontal
        flow.minimumInteritemSpacing = 0
        flow.minimumLineSpacing = 0
        flow.sectionInset = UIEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
        grid.backgroundColor = .clear
        grid.contentInsetAdjustmentBehavior = .never
        for scroll in [grid, navigation] {
            scroll.showsHorizontalScrollIndicator = false
            scroll.topEdgeEffect.isHidden = true
            scroll.bottomEdgeEffect.isHidden = true
            scroll.leftEdgeEffect.isHidden = true
            scroll.rightEdgeEffect.isHidden = true
        }
        grid.register(EmojiCell.self, forCellWithReuseIdentifier: "emoji")
        grid.dataSource = self
        grid.delegate = self
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
        hold.delegate = self
        grid.addGestureRecognizer(hold)
        addSubview(grid)
        preview.isHidden = true
        preview.isUserInteractionEnabled = false
        preview.isAccessibilityElement = false
        preview.font = .systemFont(ofSize: 38)
        preview.textAlignment = .center
        preview.backgroundColor = .secondarySystemGroupedBackground
        preview.layer.cornerRadius = 12
        preview.clipsToBounds = true
        addSubview(preview)
        addSubview(navigation)
        for (index, category) in Self.categories.enumerated() {
            let button = UIButton(type: .system)
            button.setImage(UIImage(systemName: category.1), for: .normal)
            button.setPreferredSymbolConfiguration(.init(pointSize: 17, weight: .medium), forImageIn: .normal)
            button.addAction(UIAction { [weak self] _ in self?.jump(to: index) }, for: .touchUpInside)
            navigation.addSubview(button)
            buttons.append(button)
        }
        localize()
        Task { [weak self] in
            guard let catalog = await EmojiCatalog.bundled.value, let self else { return }
            self.catalog = catalog
            self.reload()
        }
    }

    required init?(coder: NSCoder) { nil }

    private func reload() {
        guard let catalog else { return }
        sections = [catalog.frequent(usage ?? EmojiUsage())] + catalog.sections
        grid.reloadData()
        setNeedsLayout()
    }

    private func localize() {
        for (index, button) in buttons.enumerated() {
            button.accessibilityLabel = strings.text(Self.categories[index].0)
        }
        selectCategory(selected)
        options.accessibilityLabel = strings.text("Emoji settings")
        updateMenu()
    }

    private func updateMenu() {
        guard let usage else { return }
        let remember = UIAction(title: strings.text("Remember frequently used emoji"),
                                state: usage.enabled ? .on : .off) { [weak self] _ in
            self?.usage?.setEnabled(!usage.enabled)
            self?.saveChanges()
        }
        let clear = UIAction(title: strings.text("Clear frequently used emoji"), image: UIImage(systemName: "trash"),
                             attributes: usage.ranked.isEmpty ? [.disabled, .destructive] : .destructive) { [weak self] _ in
            self?.usage?.clear()
            self?.saveChanges()
        }
        options.menu = UIMenu(children: [remember, clear])
    }

    private func saveChanges() {
        guard superview != nil, !isHidden, let usage else { return }
        save(usage)
        updateMenu()
        reload()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let header: CGFloat = composing ? 0 : 36
        title.isHidden = composing
        options.isHidden = composing || usage == nil
        title.frame = CGRect(x: 14, y: 0, width: max(0, bounds.width - 64), height: header)
        options.frame = CGRect(x: bounds.width - 48, y: 0, width: 46, height: header)
        let bottom = bounds.height - Self.bottomHeight
        let left = Self.keyWidth * (hasGlobe ? 2 : 1)
        navigation.frame = CGRect(x: left, y: bottom, width: max(0, bounds.width - left - Self.keyWidth),
                                  height: Self.bottomHeight)
        let visibleTabs = max(1, min(CGFloat(buttons.count), floor(navigation.bounds.width / 25)))
        let tab = min(52, navigation.bounds.width / visibleTabs)
        let span = tab * CGFloat(buttons.count)
        let margin = max(0, (navigation.bounds.width - span) / 2)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: margin + tab * CGFloat(index), y: 5, width: tab, height: 36)
            button.layer.cornerRadius = min(tab, 36) / 2
            button.isEnabled = index < sections.count
        }
        navigation.contentSize = CGSize(width: span, height: 36)

        let size = CGSize(width: bounds.width, height: max(1, bottom - header))
        guard size.width > 0, geometry != size else { return }
        geometry = size
        preview.isHidden = true
        dismissPicker()
        let rows = max(1, Int(size.height / 40))
        let columns = max(1, ((size.width - 10) / 43).rounded())
        flow.itemSize = CGSize(width: (size.width - 10) / columns, height: floor(size.height / CGFloat(rows)))
        let previous = selected
        grid.frame = CGRect(origin: CGPoint(x: 0, y: header), size: size)
        grid.layoutIfNeeded()
        jump(to: previous)
    }

    private func jump(to index: Int) {
        guard sections.indices.contains(index) else { return }
        dismissPicker()
        grid.stopScrollingAndZooming()
        grid.layoutIfNeeded()
        let path = IndexPath(item: 0, section: index)
        guard let frame = grid.layoutAttributesForItem(at: path)?.frame else { return }
        grid.contentOffset.x = max(0, frame.minX - flow.sectionInset.left)
        selectCategory(index)
    }

    private func selectCategory(_ index: Int) {
        selected = index
        title.text = strings.text(Self.categories[index].0)
        for (i, button) in buttons.enumerated() {
            button.tintColor = i == index ? .label : .secondaryLabel
            button.backgroundColor = i == index ? KeyboardView.keyColor : .clear
            button.accessibilityTraits = i == index ? [.button, .selected] : .button
        }
        navigation.scrollRectToVisible(buttons[index].frame, animated: false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === grid else { return }
        let point = CGPoint(x: grid.bounds.minX + flow.itemSize.width / 2, y: flow.itemSize.height / 2)
        if let path = grid.indexPathForItem(at: point), path.section != selected {
            selectCategory(path.section)
        }
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int { sections.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        sections[section].count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
        let cell = grid.dequeueReusableCell(withReuseIdentifier: "emoji", for: path) as! EmojiCell
        let family = sections[path.section][path.item]
        var variants: UIAccessibilityCustomAction?
        if family.choices.count > 1 {
            variants = UIAccessibilityCustomAction(name: strings.text("Choose variant")) { [weak self] _ in
                self?.showPicker(at: path)
                return true
            }
        }
        cell.display(usage?.preferred(family) ?? family.base, variants: variants)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt path: IndexPath) {
        grid.deselectItem(at: path, animated: false)
        guard picker == nil else { return }
        let family = sections[path.section][path.item]
        choose(usage?.preferred(family) ?? family.base, family: family)
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt path: IndexPath) {
        guard let cell = grid.cellForItem(at: path) as? EmojiCell else { return }
        let anchor = cell.convert(cell.bounds, to: self)
        let x = min(max(2, anchor.midX - 27), bounds.width - 56)
        preview.frame = CGRect(x: x, y: max(0, anchor.minY - 52), width: 54, height: 52)
        preview.text = cell.glyph.text
        preview.isHidden = false
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt path: IndexPath) {
        preview.isHidden = true
    }

    private func choose(_ choice: String, family: EmojiFamily) {
        guard superview != nil, !isHidden else { return }
        dismissPicker()
        guard insert(choice), var usage, usage.enabled else { return }
        usage.record(choice, in: family)
        self.usage = usage
        save(usage)
        updateMenu()
        // Keep targets still during repeated taps. Reorder on the next visit.
        if family.choices.count > 1 {
            let paths = grid.indexPathsForVisibleItems.filter { sections[$0.section][$0.item].base == family.base }
            grid.reconfigureItems(at: paths)
        }
    }

    func showPicker(at path: IndexPath) {
        guard picker == nil, let cell = grid.cellForItem(at: path) else { return }
        let family = sections[path.section][path.item]
        guard family.choices.count > 1 else { return }
        preview.isHidden = true
        let popup = EmojiVariants(frame: CGRect(x: 0, y: 0, width: bounds.width, height: grid.frame.maxY),
                                  anchor: cell.convert(cell.bounds, to: self),
                                  choices: family.choices, strings: strings)
        popup.select = { [weak self, weak popup] text in
            guard let self, let popup, self.picker === popup else { return }
            if let text { self.choose(text, family: family) }
            else { self.dismissPicker() }
        }
        picker = popup
        addSubview(popup)
        UIAccessibility.post(notification: .layoutChanged, argument: popup)
    }

    private func dismissPicker() {
        picker?.removeFromSuperview()
        picker = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let path = grid.indexPathForItem(at: touch.location(in: grid)) else { return false }
        return sections[path.section][path.item].choices.count > 1
    }

    @objc private func hold(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            if let path = grid.indexPathForItem(at: gesture.location(in: grid)) { showPicker(at: path) }
        case .changed: picker?.track(gesture.location(in: self))
        case .ended: picker?.finish()
        case .cancelled, .failed: dismissPicker()
        default: break
        }
    }
}

/// Keep every choice inside the keyboard, including the 25 two-person tone pairs.
private final class EmojiVariants: UIControl {
    var select: ((String?) -> Void)?
    private let bubble = UIView()
    private var buttons: [UIButton] = []
    private var hoveredButton: UIButton?
    private let anchor: CGRect
    private var dragged = false

    init(frame: CGRect, anchor: CGRect, choices: [String], strings: KeyboardStrings) {
        self.anchor = anchor
        super.init(frame: frame)
        accessibilityViewIsModal = true
        backgroundColor = UIColor.black.withAlphaComponent(0.12)
        addAction(UIAction { [weak self] _ in self?.select?(nil) }, for: .touchUpInside)
        let columns = min(bounds.width >= 480 ? 9 : 6, choices.count)
        let rows = (choices.count + columns - 1) / columns
        let side = min(44, floor((bounds.width - 20) / CGFloat(columns)),
                       floor((bounds.height - 12) / CGFloat(rows)))
        let width = CGFloat(columns) * side + 8
        let height = CGFloat(rows) * side + 8
        let x = min(max(4, anchor.midX - width / 2), bounds.width - width - 4)
        let y = anchor.minY > height ? anchor.minY - height : min(anchor.maxY, bounds.height - height - 2)
        bubble.frame = CGRect(x: x, y: y, width: width, height: height)
        bubble.backgroundColor = .secondarySystemGroupedBackground
        bubble.layer.cornerRadius = 14
        bubble.layer.shadowOpacity = 0.2
        bubble.layer.shadowRadius = 7
        bubble.layer.shadowOffset = CGSize(width: 0, height: 3)
        addSubview(bubble)
        for (index, choice) in choices.enumerated() {
            let button = UIButton(type: .custom)
            button.frame = CGRect(x: 4 + CGFloat(index % columns) * side, y: 4 + CGFloat(index / columns) * side,
                                  width: side, height: side)
            button.layer.cornerRadius = 9
            button.titleLabel?.font = .systemFont(ofSize: min(31, side - 4))
            button.setTitle(choice, for: .normal)
            button.addAction(UIAction { [weak self] _ in self?.select?(choice) }, for: .touchUpInside)
            bubble.addSubview(button)
            buttons.append(button)
        }
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: strings.text("Cancel")) { [weak self] _ in
            self?.accessibilityPerformEscape() ?? false
        }]
    }

    required init?(coder: NSCoder) { nil }

    override func accessibilityPerformEscape() -> Bool {
        select?(nil)
        return true
    }

    func track(_ point: CGPoint) {
        guard dragged || !anchor.contains(point) else { return }
        dragged = true
        hoveredButton?.backgroundColor = .clear
        hoveredButton = buttons.first { $0.frame.contains(convert(point, to: bubble)) }
        hoveredButton?.backgroundColor = .systemBlue
    }

    func finish() {
        if dragged { select?(hoveredButton?.currentTitle) }
    }
}
