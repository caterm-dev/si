import UIKit

/// A comma on tap and a period on an upward drag or slide out, committed only on release.
final class PunctuationKey: UIButton {
    private var comma = "，"
    private var period = "。"
    var insert: ((String) -> Void)?
    var preview: ((String?) -> Void)?
    private let hint = UILabel()
    private var origin: CGPoint?
    private var previewed: String?

    init() {
        super.init(frame: .zero)
        hint.text = period
        hint.font = .systemFont(ofSize: 13, weight: .medium)
        hint.textColor = .secondaryLabel
        hint.textAlignment = .center
        hint.isAccessibilityElement = false
        hint.isUserInteractionEnabled = false
        addSubview(hint)
        isExclusiveTouch = true
    }

    required init?(coder: NSCoder) { nil }

    func display(comma: String, period: String) {
        if self.comma != comma || self.period != period { cancelTracking(with: nil) }
        self.comma = comma
        self.period = period
        configuration?.title = comma
        hint.text = period
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hint.frame = CGRect(x: 3, y: 7, width: bounds.width - 6, height: 14)
    }

    override var isHighlighted: Bool {
        didSet { hint.textColor = isHighlighted ? .systemBackground : .secondaryLabel }
    }

    private func selection(at point: CGPoint) -> String? {
        guard let origin else { return nil }
        if point.y <= origin.y - 18 || !bounds.contains(point) { return "." }
        return ","
    }

    func begin(at point: CGPoint) {
        origin = point
        move(to: point)
    }

    func move(to point: CGPoint) {
        let text = selection(at: point)
        isHighlighted = text != nil
        guard text != previewed else { return }
        previewed = text
        preview?(text.map { $0 == "," ? comma : period })
    }

    func finish(at point: CGPoint) {
        let text = selection(at: point)
        cancel()
        if let text { insert?(text) }
    }

    func cancel() {
        origin = nil
        isHighlighted = false
        previewed = nil
        preview?(nil)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelTracking(with: nil) }
    }

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        begin(at: touch.location(in: self))
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        move(to: touch.location(in: self))
        return origin != nil
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        guard let touch else { cancel(); return }
        finish(at: touch.location(in: self))
    }

    override func cancelTracking(with event: UIEvent?) {
        super.cancelTracking(with: event)
        cancel()
    }

    override func accessibilityActivate() -> Bool {
        guard isEnabled, !isHidden else { return false }
        insert?(",")
        return true
    }
}
