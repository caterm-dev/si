import UIKit
import SICore

/// Synthetic offscreen UIKit checks. Physical touch and extension hosts remain manual.
@MainActor
func checkKeyboardLayouts() async throws -> KeyboardView {
    let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 393, height: 264))
    var profile = KeyboardProfile()
    profile.keyboardLayout = .grouped
    profile.ranking = false
    keyboard.apply(profile)
    keyboard.layoutIfNeeded()
    let strings = KeyboardStrings(.system)
    let buttons = keyboard.subviews.compactMap { $0 as? UIButton }
    func key(_ name: String) -> UIButton {
        buttons.first { !$0.isHidden && ($0.accessibilityLabel == strings.text(name) || $0.configuration?.title == name) }!
    }
    func group(_ letters: String) -> UIButton {
        buttons.first { button in
            !button.isHidden && button.menu?.children.compactMap { ($0 as? UIAction)?.title }.joined() == letters
        }!
    }
    func settle() async throws {
        for _ in 0..<2000 where keyboard.session.awaitingCandidates {
            try await Task.sleep(for: .milliseconds(5))
        }
        precondition(!keyboard.session.awaitingCandidates)
    }
    let shift = key("Shift")
    let delete = key("Delete")
    let space = key("Space")
    let enter = key("Return")
    let field = UITextView()
    keyboard.session.insert = { field.insertText($0) }
    keyboard.session.erase = { field.deleteBackward() }
    keyboard.session.setMarkedText = { text, range in
        field.setMarkedText(text, selectedRange: range)
        if text.isEmpty { field.unmarkText() }
    }
    keyboard.session.precedingText = { field.text }

    for width in [320.0, 393.0, 740.0] {
        keyboard.frame.size.width = width
        keyboard.layoutIfNeeded()
        let g = buttons.first { !$0.isHidden && $0.configuration?.title == "g" }!
        precondition(abs(group("as").frame.width - 2 * g.frame.width) < 0.01)
        precondition(abs(group("cvb").frame.width * 2 - group("zx").frame.width * 3) < 0.01)
        precondition(shift.frame.maxX <= group("zx").frame.minX + 0.01)
        precondition(group("nm").frame.maxX <= delete.frame.minX + 0.01)
        precondition(space.frame.width > 0 && enter.frame.maxX <= keyboard.bounds.maxX)
    }

    shift.sendActions(for: .touchUpInside)
    let upper = group("HJ")
    precondition(upper.menu?.children.count == 2)
    let h = upper.menu!.children.compactMap { $0 as? UIAction }.first { $0.title == "H" }!
    upper.sendAction(h)
    precondition(keyboard.session.buffer == "H")
    precondition(group("qw").menu != nil) // Shift resets after one letter.
    delete.sendActions(for: .touchUpInside)
    precondition(keyboard.session.buffer.isEmpty)
    for letters in ["nm", "ui", "hj", "as", "op"] {
        group(letters).sendActions(for: .touchUpInside)
    }
    space.sendActions(for: .touchUpInside)
    try await settle()
    precondition(field.text == "你好" && keyboard.session.buffer.isEmpty)
    delete.sendActions(for: .touchUpInside)
    precondition(field.text == "你")
    field.text = ""
    group("qw").sendActions(for: .touchUpInside)
    enter.sendActions(for: .touchUpInside)
    precondition(field.text == "[qw]")
    enter.sendActions(for: .touchUpInside)
    precondition(field.text == "[qw]\n")
    keyboard.reset()

    profile.keyboardLayout = .standard
    keyboard.apply(profile)
    keyboard.layoutIfNeeded()
    let letters = buttons.filter { button in
        guard !button.isHidden, let title = button.configuration?.title else { return false }
        return title.count == 1 && title.allSatisfy { $0.isASCII && $0.isLowercase }
    }
    precondition(letters.count == 26)
    profile.keyboardLayout = .grouped
    keyboard.apply(profile)
    keyboard.layoutIfNeeded()
    key("123").sendActions(for: .touchUpInside)
    keyboard.layoutIfNeeded()
    precondition(buttons.contains { !$0.isHidden && $0.configuration?.title == "1" })
    key("ABC").sendActions(for: .touchUpInside)
    keyboard.layoutIfNeeded()
    precondition(group("cvb").menu?.children.count == 3)
    keyboard.reset()
    return keyboard
}
