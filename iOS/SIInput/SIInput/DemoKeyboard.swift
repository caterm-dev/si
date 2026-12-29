import SwiftUI

struct PracticeText {
    var before = ""
    var after = ""

    mutating func move(by offset: Int) {
        if offset < 0 {
            let moved = before.suffix(-offset)
            after.insert(contentsOf: moved, at: after.startIndex)
            before.removeLast(moved.count)
        } else {
            let moved = after.prefix(offset)
            before.append(contentsOf: moved)
            after.removeFirst(moved.count)
        }
    }
}

struct DemoKeyboard: UIViewRepresentable {
    @Binding var text: PracticeText
    @Binding var marked: KeyboardSpelling
    let profile: KeyboardProfile
    var recordGroup: ((String) -> Void)? = nil
    var recordDelete: (() -> Void)? = nil

    func makeUIView(context: Context) -> KeyboardView {
        let keyboard = KeyboardView()
        keyboard.didTypeLetterGroup = recordGroup
        keyboard.didEraseKey = recordDelete
        keyboard.displaySpelling = { spelling in
            if marked != spelling { marked = spelling }
        }
        keyboard.session.insert = { text.before.append($0) }
        keyboard.session.erase = { _ = text.before.popLast() }
        keyboard.session.moveDocumentCaret = { text.move(by: $0) }
        keyboard.session.precedingText = { text.before }
        keyboard.session.followingText = { text.after }
        return keyboard
    }

    func updateUIView(_ keyboard: KeyboardView, context: Context) {
        keyboard.didTypeLetterGroup = recordGroup
        keyboard.didEraseKey = recordDelete
        keyboard.apply(profile)
    }

    static func dismantleUIView(_ keyboard: KeyboardView, coordinator: ()) {
        keyboard.displaySpelling = nil
        keyboard.didTypeLetterGroup = nil
        keyboard.didEraseKey = nil
        keyboard.reset()
    }
}
