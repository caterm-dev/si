import UIKit

/// Decorative letter caps inside one UIButton. The whole key remains one target.
@MainActor
final class GroupedKeyCaps: UIView {
    private let stack = UIStackView()
    private var labels: [UILabel] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 3
        addSubview(stack)
    }

    required init?(coder: NSCoder) { nil }

    func display(_ letters: String, highlighted: Bool) {
        let characters = Array(letters)
        while labels.count < characters.count {
            let label = UILabel()
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 24)
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.7
            label.backgroundColor = UIColor.label.withAlphaComponent(0.06)
            label.layer.cornerRadius = 4
            label.clipsToBounds = true
            stack.addArrangedSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            label.isHidden = index >= characters.count
            if index < characters.count { label.text = String(characters[index]) }
            label.textColor = highlighted ? .systemBackground : .label
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        stack.frame = bounds.insetBy(dx: 7, dy: 9.5)
    }
}
