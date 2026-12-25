import SICore
import UIKit

/// Offscreen checks of the production tracking callbacks, layout and session wiring.
@MainActor
func checkPunctuationKey() {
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

    // The settings refresh cancels an in-flight choice and updates both glyphs.
    key.begin(at: center)
    profile.punctuation = PunctuationConfiguration(defaultStyle: .english)
    keyboard.apply(profile)
    key.finish(at: up)
    precondition(output == expected && key.configuration?.title == ",")
    let hint = key.subviews.compactMap { $0 as? UILabel }.first { $0.text == "." }
    precondition(hint != nil)
    precondition(key.accessibilityActivate())
    let periodAction = key.accessibilityCustomActions!.first!
    precondition(periodAction.actionHandler!(periodAction))
    expected += ",."
    precondition(output == expected)

    // Use the existing editable-symbol policy during a composition.
    profile.punctuationBehavior = PunctuationBehavior.asTyped.rawValue
    keyboard.apply(profile)
    keyboard.session.type("host")
    key.begin(at: center)
    key.finish(at: up)
    precondition(keyboard.session.input.buffer == "host.")
    keyboard.session.type("\n")
    precondition(output == expected + "host.")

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
    keyboard.perform(NSSelectorFromString("toggleEmoji"))
    keyboard.setNeedsLayout()
    keyboard.layoutIfNeeded()
    precondition(key.isHidden && !key.accessibilityActivate())
    precondition(!periodAction.actionHandler!(periodAction))
    keyboard.reset()
    keyboard.layoutIfNeeded()
    precondition(!key.isHidden)
    print("Punctuation key: tap, upward drag, slide out in every direction, reversal, cancellation, styles, accessibility and bottom-row layout passed")
}
