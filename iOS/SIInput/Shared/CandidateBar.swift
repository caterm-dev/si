import UIKit
import SICore

/// A pan that begins on a candidate must cancel that button's pending tap.
private final class CandidateScrollView: UICollectionView {
    override func touchesShouldCancel(in view: UIView) -> Bool {
        view is UIControl || super.touchesShouldCancel(in: view)
    }
}

private final class CandidateCell: UICollectionViewCell {
    let button = UIButton(type: .system)
    var select: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.frame = contentView.bounds
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        button.titleLabel?.numberOfLines = 0
        button.titleLabel?.lineBreakMode = .byCharWrapping
        button.titleLabel?.textAlignment = .center
        button.addAction(UIAction { [weak self] _ in self?.select?() }, for: .touchUpInside)
        contentView.addSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    override func prepareForReuse() {
        super.prepareForReuse()
        button.cancelTracking(with: nil)
        select = nil
        backgroundConfiguration = nil
    }
}

@MainActor
final class CandidateBar: UIView, UICollectionViewDataSource {
    private let status = UILabel()
    private let expand = UIButton(type: .system)
    private let separator = UIView()
    private let layout = CandidateLayout()
    private lazy var scroll = CandidateScrollView(frame: .zero, collectionViewLayout: layout)

    // Preserve the displayed revision while suggestions or a new spelling are pending.
    private enum Item {
        case notice(String)
        case idle(String, Int)
        case command(QuickCommand)
        case candidate(InputCandidate, Int)

        var title: String {
            switch self {
            case .notice(let text), .idle(let text, _): text
            case .command(let command): "↳ " + command.rawValue
            case .candidate(let row, _): row.text
            }
        }
    }
    private var items: [Item] = []
    private var idleSource = ""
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
            layout.expanded = expanded
            resetScroll()
            setNeedsLayout()
            superview?.setNeedsLayout()
        }
    }
    let learning = UIButton(type: .system)
    var keyFeedback: (() -> Void)?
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
        scroll.backgroundColor = .clear
        scroll.allowsSelection = false
        scroll.register(CandidateCell.self, forCellWithReuseIdentifier: "candidate")
        scroll.dataSource = self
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
    }

    func update() {
        let buffer = session.buffer
        let idle = buffer.isEmpty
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
        if idle || displayedBuffer != buffer {
            displayedBuffer = buffer
            resetScroll()
        }
        items.removeAll(keepingCapacity: true)
        if idle {
            if showsLearningNotice {
                items.append(.notice(strings.text("Sentence Learning is on · Manage")))
            }
            idleSource = strings.text(session.suggestions.isEmpty ? "Quick reply" : "Next word")
            for (index, text) in session.idleItems.enumerated() { items.append(.idle(text, index)) }
        } else {
            if let command = session.command { items.append(.command(command)) }
            for (index, row) in session.rows.enumerated() { items.append(.candidate(row, index)) }
        }
        layout.configure(titles: items.map(\.title), font: .systemFont(ofSize: CGFloat(session.profile.candidateSize)),
                         idle: idle, notice: idle && showsLearningNotice)
        scroll.reloadData()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "candidate", for: indexPath) as! CandidateCell
        let item = items[indexPath.item]
        let revision = renderedRevision
        let button = cell.button
        button.setTitle(item.title, for: .normal)
        button.titleLabel?.font = layout.font
        switch item {
        case .notice(let title):
            button.titleLabel?.font = .preferredFont(forTextStyle: .subheadline)
            button.accessibilityLabel = title
            var background = UIBackgroundConfiguration.clear()
            background.backgroundColor = KeyboardView.keyColor.withAlphaComponent(0.75)
            background.backgroundInsets = .init(top: 4, leading: 0, bottom: 4, trailing: 0)
            background.cornerRadius = 10
            cell.backgroundConfiguration = background
            cell.select = { [weak self] in self?.learning.sendActions(for: .touchUpInside) }
        case .idle(let text, let index):
            button.accessibilityLabel = "\(text), \(idleSource)"
            cell.select = { [weak session] in
                if let revision { session?.selectIdleItem(index, revision: revision) }
            }
        case .command(let command):
            button.accessibilityLabel = strings.format("Generate %@", command.rawValue)
            cell.select = { [weak session] in
                if let revision { session?.runCommand(revision: revision) }
            }
        case .candidate(let row, let index):
            button.accessibilityLabel = "\(row.text), \(strings.description(for: row))"
            cell.select = { [weak session] in
                if let revision { session?.select(index, revision: revision) }
            }
        }
        let select = cell.select
        cell.select = { [weak self] in
            if let self, self.session.validDocument(), revision == self.session.revision,
               !self.session.showingPreviousRows, !self.session.awaitingSuggestions {
                self.keyFeedback?()
            }
            select?()
        }
        return cell
    }
}
