import SICore
import UIKit

/// Offscreen checks of the production tracking callbacks, layout and session wiring.
@MainActor
func checkPunctuationKey() async throws {
    let keyboard = KeyboardView(frame: CGRect(x: 0, y: 0, width: 393, height: 264))
    let key = keyboard.subviews.compactMap { $0 as? PunctuationKey }.first!
    var profile = KeyboardProfile()
    profile.displayLanguage = .english
    profile.ranking = false
    profile.nextWordSuggestions = false
    keyboard.apply(profile)
    keyboard.layoutIfNeeded()
    var output = ""
    keyboard.session.insert = { output += $0 }
    let center = CGPoint(x: key.bounds.midX, y: key.bounds.midY)
    let up = CGPoint(x: center.x, y: center.y - 24)

    key.begin(at: center)
    precondition(output.isEmpty && key.isHighlighted)
    key.finish(at: center)
    precondition(output == "，" && !key.isHighlighted)
    key.begin(at: center)
    key.move(to: up)
    precondition(output == "，" && key.isHighlighted)
    key.finish(at: up)
    precondition(output == "，。" && !key.isHighlighted)
    key.finish(at: up)
    precondition(output == "，。")

    key.begin(at: center)
    key.move(to: up)
    key.move(to: center)
    key.finish(at: center)
    precondition(output == "，。，")
    var expected = output
    for outside in [CGPoint(x: key.bounds.maxX + 30, y: center.y),
                    CGPoint(x: -30, y: center.y),
                    CGPoint(x: center.x, y: key.bounds.maxY + 30),
                    CGPoint(x: center.x, y: -3 * key.bounds.height),
                    CGPoint(x: key.bounds.maxX + 30, y: -3 * key.bounds.height)] {
        key.begin(at: center)
        key.move(to: outside)
        precondition(output == expected && key.isHighlighted)
        key.finish(at: outside)
        expected += "。"
        precondition(output == expected && !key.isHighlighted)
        key.finish(at: outside)
        precondition(output == expected)
    }
    key.begin(at: center)
    key.move(to: up)
    keyboard.reset()
    key.finish(at: up)
    precondition(output == expected)

    precondition(key.configuration?.title == "，")
    let hint = key.subviews.compactMap { $0 as? UILabel }.first { $0.text == "。" }
    precondition(hint != nil)
    precondition(key.accessibilityActivate())
    let periodAction = key.accessibilityCustomActions!.first!
    precondition(periodAction.actionHandler!(periodAction))
    expected += "，。"
    precondition(output == expected)

    // English/code symbols remain editable; the main key sends its Chinese glyph exactly.
    keyboard.session.type("host")
    key.begin(at: center)
    key.finish(at: up)
    for _ in 0..<500 where keyboard.session.input.pendingCandidateRequest != nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(keyboard.session.input.pendingCandidateRequest == nil)
    precondition(keyboard.session.input.buffer == "host。")
    keyboard.session.type("\n")
    expected += "host。"
    precondition(output == expected)

    for size in [CGSize(width: 320, height: 264), CGSize(width: 393, height: 264), CGSize(width: 844, height: 208)] {
        for globe in [false, true] {
            keyboard.frame.size = size
            keyboard.globe.isHidden = !globe
            keyboard.setNeedsLayout()
            keyboard.layoutIfNeeded()
            let bottom = keyboard.subviews.compactMap { $0 as? UIButton }
                .filter { !$0.isHidden && $0.frame.minY == key.frame.minY }.sorted { $0.frame.minX < $1.frame.minX }
            let index = bottom.firstIndex { $0 === key }!
            precondition(index == 1 && bottom[index - 1].configuration?.title == "123")
            let space = bottom.firstIndex { $0.accessibilityLabel == "Space" }!
            precondition(bottom[index + 1] === (globe ? keyboard.globe : bottom[space]))
            precondition(bottom[space + 1].accessibilityLabel == "Emoji")
            precondition(bottom[space + 2].accessibilityLabel == "Return")
            precondition(bottom[space].frame.width >= size.width * 0.25)
            for pair in zip(bottom, bottom.dropFirst()) {
                precondition(pair.0.frame.maxX <= pair.1.frame.minX + 0.01)
            }
            precondition(key.frame.maxX <= keyboard.bounds.maxX)
        }
    }
    // The command-line probe has no UIApplication action dispatcher.
    func action(_ selector: String) {
        keyboard.perform(NSSelectorFromString(selector))
        keyboard.setNeedsLayout()
        keyboard.layoutIfNeeded()
    }
    func button(_ label: String) -> UIButton {
        keyboard.subviews.compactMap { $0 as? UIButton }.first { $0.accessibilityLabel == label }!
    }
    func checkRows(_ rows: [String], symbolPage: Bool = false) {
        let characterKeys = keyboard.subviews.compactMap { $0 as? UIButton }.filter {
            !$0.isHidden && $0.frame.minY < key.frame.minY &&
                !["Shift", "Numbers", "More symbols", "Delete"].contains($0.accessibilityLabel ?? "")
        }
        precondition(characterKeys.compactMap { $0.configuration?.title } == rows.flatMap { $0.map(String.init) })
        for character in characterKeys {
            let title = character.configuration!.title!
            keyboard.perform(NSSelectorFromString("typeCharacter:"), with: character)
            expected += title
            precondition(output == expected)
            if title.first!.isPunctuation {
                precondition(button("Emoji").configuration?.image != nil)
                precondition(key.configuration?.title == "，")
                precondition(characterKeys.first?.configuration?.title == "q")
                action("toggleMode")
                if symbolPage { action("toggleShift") }
            } else {
                precondition(button("Switch symbol language").configuration?.title != nil)
            }
        }
    }
    action("toggleMode")
    let language = button("Switch symbol language")
    precondition(language.configuration?.title == "中" && language.configuration?.image == nil)
    checkRows(KeyboardSymbols.chinese.numberRows)
    // Changing symbol language cancels an unfinished punctuation gesture.
    key.begin(at: center)
    action("toggleEmoji")
    key.finish(at: up)
    precondition(output == expected)
    precondition(language.configuration?.title == "英" && language.accessibilityValue == "English symbols")
    precondition(key.accessibilityActivate())
    precondition(key.configuration?.title == "，" && button("Emoji").configuration?.image != nil)
    action("toggleMode")
    precondition(periodAction.actionHandler!(periodAction))
    expected += ",."
    precondition(output == expected)
    precondition(key.configuration?.title == "，" && button("Emoji").configuration?.image != nil)
    action("toggleMode")
    checkRows(KeyboardSymbols.english.numberRows)
    action("toggleShift")
    checkRows(KeyboardSymbols.english.symbolRows, symbolPage: true)
    action("toggleEmoji")
    checkRows(KeyboardSymbols.chinese.symbolRows, symbolPage: true)
    precondition(language.configuration?.title == "中")
    action("toggleShift")
    checkRows(KeyboardSymbols.chinese.numberRows)
    action("toggleEmoji")
    action("toggleMode")
    precondition(key.configuration?.title == "，")
    precondition(button("Emoji").configuration?.image != nil)
    // Returning to numbers retains the keyboard-local symbol choice.
    action("toggleMode")
    checkRows(KeyboardSymbols.english.numberRows)
    // A punctuation gesture returns immediately even while conversion is pending.
    keyboard.session.type("nihao")
    key.begin(at: center)
    key.finish(at: center)
    precondition(button("Emoji").configuration?.image != nil)
    let q = keyboard.subviews.compactMap { $0 as? UIButton }.first { $0.configuration?.title == "q" }!
    keyboard.perform(NSSelectorFromString("typeCharacter:"), with: q)
    for _ in 0..<500 where keyboard.session.input.pendingCandidateRequest != nil {
        try await Task.sleep(for: .milliseconds(10))
    }
    precondition(keyboard.session.input.pendingCandidateRequest == nil)
    precondition(keyboard.session.input.buffer == "q")
    keyboard.session.type("\n")
    expected += "你好,q"
    precondition(output == expected)
    // Reopening retains English symbols after the automatic return.
    action("toggleMode")
    precondition(language.configuration?.title == "英")
    action("toggleMode")
    action("toggleEmoji")
    precondition(key.isHidden && !key.accessibilityActivate())
    precondition(!periodAction.actionHandler!(periodAction))
    keyboard.reset()
    keyboard.layoutIfNeeded()
    precondition(!key.isHidden && key.configuration?.title == "，")
    print("Punctuation key: tracking, exact glyphs, accessibility, layout, symbol language and automatic return to letters passed")
}
