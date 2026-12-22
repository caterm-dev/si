import SwiftUI

struct DemoKeyboard: UIViewRepresentable {
    @Binding var text: String
    @Binding var marked: KeyboardSpelling
    let profile: KeyboardProfile

    func makeUIView(context: Context) -> KeyboardView {
        let keyboard = KeyboardView()
        keyboard.displaySpelling = { spelling in
            if marked != spelling { marked = spelling }
        }
        keyboard.session.insert = { text.append($0) }
        keyboard.session.erase = { _ = text.popLast() }
        keyboard.session.precedingText = { text }
        return keyboard
    }

    func updateUIView(_ keyboard: KeyboardView, context: Context) {
        keyboard.apply(profile)
    }

    static func dismantleUIView(_ keyboard: KeyboardView, coordinator: ()) {
        keyboard.displaySpelling = nil
        keyboard.reset()
    }
}
