import SwiftUI

struct DemoKeyboard: UIViewRepresentable {
    @Binding var text: String

    func makeUIView(context: Context) -> KeyboardView {
        let keyboard = KeyboardView()
        keyboard.insert = { text.append($0) }
        keyboard.deleteBackward = { _ = text.popLast() }
        return keyboard
    }

    func updateUIView(_ keyboard: KeyboardView, context: Context) {}
}
