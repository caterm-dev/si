import UIKit
import SICore

/// A pan that begins on a candidate must cancel that button's pending tap.
private final class CandidateScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIControl || super.touchesShouldCancel(in: view)
    }
}

@MainActor
final class CandidateBar: UIView {
    private let status = UILabel()
    private var dividers: [UIView] = []
    private let expand = UIButton(type: .system)
    private let separator = UIView()
    private let scroll = CandidateScrollView()
    private var buttons: [UIButton] = []
    var strings = KeyboardStrings(.system) {
        didSet {
            refreshLabels()
            renderedRevision = nil
        }
    }
    private var renderedRevision: Int?
    private var displayedBuffer = ""
    private(set) var expanded = false {
        didSet {
            guard oldValue != expanded else { return }
            expand.setImage(UIImage(systemName: expanded ? "chevron.up" : "chevron.down"), for: .normal)
            expand.accessibilityLabel = strings.text(expanded ? "Collapse candidates" : "Expand candidates")
            resetScroll()
            setNeedsLayout()
            superview?.setNeedsLayout()
        }
    }
    let learning = UIButton(type: .system)
    var showsLearningNotice = false {
        didSet {
            guard oldValue != showsLearningNotice else { return }
            renderedRevision = nil
            update()
        }
    }
    private let session: KeyboardSession
    var message: String? { didSet { if oldValue != message { update() } } }

    init(session: KeyboardSession) {
        self.session = session
        super.init(frame: .zero)
        tintColor = .label
        status.textColor = .secondaryLabel
        status.font = .preferredFont(forTextStyle: .subheadline)
        status.adjustsFontForContentSizeCategory = true
        status.numberOfLines = 2
        addSubview(status)
        expand.setImage(UIImage(systemName: "chevron.down"), for: .normal)
        learning.setImage(UIImage(systemName: "person.crop.circle"), for: .normal)
        addSubview(expand)
        addSubview(learning)
        refreshLabels()
        expand.addAction(UIAction { [weak self] _ in
            self?.expanded.toggle()
            self?.update()
        }, for: .touchUpInside)
        separator.backgroundColor = .separator
        addSubview(separator)
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        // UIKit's automatic edge blur can cover the entire single-row strip.
        scroll.topEdgeEffect.isHidden = true
        scroll.bottomEdgeEffect.isHidden = true
        scroll.leftEdgeEffect.isHidden = true
        scroll.rightEdgeEffect.isHidden = true
        scroll.isDirectionalLockEnabled = true
        scroll.canCancelContentTouches = true
        scroll.delaysContentTouches = false
        addSubview(scroll)
        update()
    }

    required init?(coder: NSCoder) { nil }

    private func refreshLabels() {
        expand.accessibilityLabel = strings.text(expanded ? "Collapse candidates" : "Expand candidates")
        learning.accessibilityLabel = strings.text("Learning")
    }

    private func resetScroll() {
        scroll.stopScrollingAndZooming()
        scroll.contentOffset = .zero
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width
        let control: CGFloat = 44
        let header = min(48, bounds.height)
        expand.frame = CGRect(x: width - control, y: 0, width: control, height: header)
        separator.frame = CGRect(x: expand.frame.minX - 1, y: 8, width: 1, height: max(0, header - 16))
        learning.frame = expand.frame
        let right = learning.isHidden ? width : learning.frame.minX
        status.frame = CGRect(x: 14, y: 0, width: max(0, right - 18), height: header)
        let scrollWidth = expand.isHidden ? right : separator.frame.minX
        scroll.frame = CGRect(x: 0, y: 0, width: max(0, scrollWidth), height: bounds.height)
        scroll.showsVerticalScrollIndicator = expanded
        guard scroll.bounds.width > 0 else { return }
        if expanded { layoutGrid() }
        else { layoutStrip() }
    }

    private func layoutStrip() {
        dividers.forEach { $0.isHidden = true }
        var x: CGFloat = 7
        for button in buttons {
            button.layoutMargins = .zero
            button.titleLabel?.numberOfLines = 1
            let width = max(44, ceil(button.intrinsicContentSize.width) + (expand.isHidden ? 6 : 10))
            button.frame = CGRect(x: x, y: 0, width: width, height: scroll.bounds.height)
            x += width + (expand.isHidden ? 5 : 9)
        }
        scroll.contentSize = CGSize(width: x, height: scroll.bounds.height)
    }

    private func layoutGrid() {
        let width = scroll.bounds.width
        // Six cells on a typical portrait phone. Longer choices span adjacent cells.
        let columns = max(1, Int((width / 59).rounded()))
        let cell = width / CGFloat(columns)
        var column = 0
        var row = 0
        var y: CGFloat = 3
        var rowHeight: CGFloat = 45
        for button in buttons {
            button.layoutMargins = UIEdgeInsets(top: 0, left: 6, bottom: 0, right: 6)
            let label = button.titleLabel
            label?.numberOfLines = 1
            let natural = ceil(button.intrinsicContentSize.width) + 16
            let span = min(columns, max(1, Int(ceil(natural / cell))))
            if column + span > columns {
                y += rowHeight
                placeDivider(row, at: y, width: width)
                row += 1
                column = 0
                rowHeight = 45
            }
            if natural > width {
                label?.numberOfLines = 0
                label?.lineBreakMode = .byCharWrapping
                let limit = CGSize(width: max(1, width - 12), height: .greatestFiniteMagnitude)
                rowHeight = max(rowHeight, ceil(label?.sizeThatFits(limit).height ?? 0) + 12)
            }
            button.frame = CGRect(x: CGFloat(column) * cell, y: y,
                                  width: CGFloat(span) * cell, height: rowHeight)
            column += span
        }
        for divider in dividers.dropFirst(row) { divider.isHidden = true }
        scroll.contentSize = CGSize(width: width, height: y + rowHeight)
    }

    private func placeDivider(_ index: Int, at y: CGFloat, width: CGFloat) {
        if index == dividers.count {
            let divider = UIView()
            divider.backgroundColor = .separator
            divider.isUserInteractionEnabled = false
            scroll.addSubview(divider)
            dividers.append(divider)
        }
        let divider = dividers[index]
        divider.isHidden = false
        divider.frame = CGRect(x: 0, y: y, width: width, height: 1 / max(1, traitCollection.displayScale))
    }

    func update() {
        let input = session.input
        let idle = input.buffer.isEmpty
        if idle { expanded = false }
        status.isHidden = !idle || message == nil
        status.text = message
        learning.isHidden = !idle || learning.allTargets.isEmpty
        scroll.isHidden = !status.isHidden
        let pending = session.showingPreviousRows || session.awaitingSuggestions
        scroll.isUserInteractionEnabled = !pending
        scroll.accessibilityElementsHidden = pending
        expand.isHidden = idle
        separator.isHidden = idle || expanded
        setNeedsLayout()

        // Keep the previous strip inert until we know whether to show quick replies.
        if session.awaitingSuggestions { return }
        // Caret and status updates must leave the ongoing gesture and its buttons intact.
        let revision = session.revision
        guard renderedRevision != revision else { return }
        renderedRevision = revision
        if idle || displayedBuffer != input.buffer {
            displayedBuffer = input.buffer
            resetScroll()
        }
        buttons.forEach { $0.removeFromSuperview() }
        buttons.removeAll(keepingCapacity: true)
        if idle {
            if showsLearningNotice {
                let title = strings.text("Sentence Learning is on · Manage")
                let notice = candidate(title, label: title, primary: true)
                notice.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
                notice.addAction(UIAction { [weak self] _ in
                    self?.learning.sendActions(for: .touchUpInside)
                }, for: .touchUpInside)
            }
            let source = strings.text(session.suggestions.isEmpty ? "Quick reply" : "Next word")
            for (index, text) in session.idleItems.enumerated() {
                let button = candidate(text, label: "\(text), \(source)", primary: false)
                button.addAction(UIAction { [weak session] _ in
                    session?.selectIdleItem(index, revision: revision)
                }, for: .touchUpInside)
            }
            return
        }
        if let command = session.command {
            let button = candidate("↳ " + command.rawValue, label: strings.format("Generate %@", command.rawValue), primary: false)
            button.addAction(UIAction { [weak session] _ in
                session?.runCommand(revision: revision)
            }, for: .touchUpInside)
        }
        for (index, row) in session.rows.enumerated() {
            let button = candidate(row.text, label: "\(row.text), \(strings.description(for: row))", primary: index == 0)
            button.addAction(UIAction { [weak session] _ in
                session?.select(index, revision: revision)
            }, for: .touchUpInside)
        }
    }

    private func candidate(_ title: String, label: String, primary: Bool) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.accessibilityLabel = label
        button.titleLabel?.font = UIFont.systemFont(ofSize: CGFloat(session.profile.candidateSize))
        if primary {
            button.insetsLayoutMarginsFromSafeArea = false
            let highlight = UIView()
            highlight.backgroundColor = KeyboardView.keyColor.withAlphaComponent(0.75)
            highlight.layer.cornerRadius = 10
            highlight.layer.cornerCurve = .continuous
            highlight.isUserInteractionEnabled = false
            highlight.translatesAutoresizingMaskIntoConstraints = false
            button.insertSubview(highlight, at: 0)
            NSLayoutConstraint.activate([
                highlight.leadingAnchor.constraint(equalTo: button.layoutMarginsGuide.leadingAnchor),
                highlight.trailingAnchor.constraint(equalTo: button.layoutMarginsGuide.trailingAnchor),
                highlight.topAnchor.constraint(equalTo: button.topAnchor, constant: 4),
                highlight.bottomAnchor.constraint(equalTo: button.bottomAnchor, constant: -4)
            ])
        }
        buttons.append(button)
        scroll.addSubview(button)
        return button
    }
}
