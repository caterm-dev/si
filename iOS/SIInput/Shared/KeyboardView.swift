import UIKit

/// Shared by the keyboard extension and the containing app's typing demo.
@MainActor
final class KeyboardView: UIView {
    var insert: (String) -> Void = { _ in }
    var deleteBackward: () -> Void = {}
    let globe = UIButton(type: .custom)

    private enum Page {
        case letters, numbers, symbols

        var rows: [String] {
            switch self {
            case .letters: ["qwertyuiop", "asdfghjkl", "zxcvbnm"]
            case .numbers: ["1234567890", "-/:;()$&@", ".,?!'\"_"]
            case .symbols: ["[]{}#%^*+=", "\\|~<>`$&@", ".,?!'\"/"]
            }
        }
    }

    private var page = Page.letters
    private var shifted = false
    private var characterRows: [[UIButton]] = []
    private let shift = UIButton(type: .custom)
    private let delete = UIButton(type: .custom)
    private let mode = UIButton(type: .custom)
    private let space = UIButton(type: .custom)
    private let enter = UIButton(type: .custom)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemGray5
        for row in page.rows {
            let buttons = row.map { _ in
                let button = UIButton(type: .custom)
                prepare(button, action: #selector(typeCharacter(_:)))
                return button
            }
            characterRows.append(buttons)
        }
        prepare(shift, action: #selector(toggleShift))
        prepare(delete, action: #selector(erase))
        prepare(mode, action: #selector(toggleMode))
        prepare(space, action: #selector(insertSpace))
        prepare(enter, action: #selector(insertReturn))
        prepare(globe, action: nil)
        globe.isHidden = true
        globe.accessibilityLabel = "Next keyboard"
        globe.configuration?.image = UIImage(systemName: "globe")
        delete.accessibilityLabel = "Delete"
        delete.configuration?.image = UIImage(systemName: "delete.left")
        space.configuration?.title = "space"
        enter.configuration?.title = "return"
        refreshKeys()
    }

    required init?(coder: NSCoder) { nil }

    private func prepare(_ key: UIButton, action: Selector?) {
        key.accessibilityTraits.insert(.keyboardKey)
        key.titleLabel?.adjustsFontSizeToFitWidth = true
        key.titleLabel?.minimumScaleFactor = 0.7
        let special = [shift, delete, mode, globe].contains(key)
        let small = special || key === enter || key === space
        var config = UIButton.Configuration.filled()
        config.contentInsets = .zero
        config.background.backgroundInsets = .init(top: 4, leading: 3, bottom: 4, trailing: 3)
        config.background.cornerRadius = 8
        config.cornerStyle = .fixed
        let fill: UIColor = special ? .systemGray3 : .secondarySystemGroupedBackground
        config.baseBackgroundColor = key === enter ? .systemTeal : fill
        config.baseForegroundColor = key === enter ? .black : .label
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = UIFont.systemFont(ofSize: small ? 16 : 22)
            return result
        }
        key.configuration = config
        if let action { key.addTarget(self, action: action, for: .touchUpInside) }
        addSubview(key)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let area = bounds.insetBy(dx: 2, dy: 2)
        let unit = area.width / 10
        let height = area.height / 4
        for (index, buttons) in characterRows.enumerated() {
            let start = area.midX - CGFloat(buttons.count) * unit / 2
            for (column, button) in buttons.enumerated() {
                button.frame = CGRect(x: start + CGFloat(column) * unit, y: area.minY + CGFloat(index) * height,
                                      width: unit, height: height)
            }
        }
        let third = area.minY + 2 * height
        shift.frame = CGRect(x: area.minX, y: third, width: 1.5 * unit, height: height)
        delete.frame = CGRect(x: area.maxX - 1.5 * unit, y: third, width: 1.5 * unit, height: height)
        let bottom = area.minY + 3 * height
        mode.frame = CGRect(x: area.minX, y: bottom, width: 1.6 * unit, height: height)
        globe.frame = CGRect(x: mode.frame.maxX, y: bottom, width: 1.3 * unit, height: height)
        enter.frame = CGRect(x: area.maxX - 2.4 * unit, y: bottom, width: 2.4 * unit, height: height)
        let left = globe.isHidden ? mode.frame.maxX : globe.frame.maxX
        space.frame = CGRect(x: left, y: bottom, width: enter.frame.minX - left, height: height)
    }

    private func refreshKeys() {
        for (row, buttons) in zip(page.rows, characterRows) {
            for (letter, button) in zip(row, buttons) {
                button.configuration?.title = shifted ? letter.uppercased() : String(letter)
            }
        }
        mode.configuration?.title = page == .letters ? "123" : "ABC"
        shift.isSelected = shifted
        shift.configuration?.baseBackgroundColor = shifted ? .systemTeal : .systemGray3
        shift.configuration?.baseForegroundColor = shifted ? .black : .label
        shift.accessibilityLabel = page == .letters ? "Shift" : (page == .numbers ? "More symbols" : "Numbers")
        shift.configuration?.image = page == .letters ? UIImage(systemName: shifted ? "shift.fill" : "shift") : nil
        shift.configuration?.title = page == .letters ? nil : (page == .numbers ? "#+=" : "123")
    }

    @objc private func typeCharacter(_ key: UIButton) {
        guard let text = key.configuration?.title else { return }
        insert(text)
        if shifted { toggleShift() }
    }

    @objc private func toggleShift() {
        switch page {
        case .letters: shifted.toggle()
        case .numbers: page = .symbols
        case .symbols: page = .numbers
        }
        refreshKeys()
    }

    @objc private func toggleMode() {
        page = page == .letters ? .numbers : .letters
        shifted = false
        refreshKeys()
    }

    @objc private func erase() { deleteBackward() }
    @objc private func insertSpace() { insert(" ") }
    @objc private func insertReturn() { insert("\n") }
}
