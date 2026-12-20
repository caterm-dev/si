import UIKit

@MainActor
final class KeyboardViewController: UIInputViewController {
    private let keyboard = KeyboardView()

    override func viewDidLoad() {
        super.viewDidLoad()
        keyboard.insert = { [weak self] text in self?.textDocumentProxy.insertText(text) }
        keyboard.deleteBackward = { [weak self] in self?.textDocumentProxy.deleteBackward() }
        keyboard.globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboard)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            keyboard.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            keyboard.topAnchor.constraint(equalTo: guide.topAnchor),
            keyboard.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if keyboard.globe.isHidden == needsInputModeSwitchKey {
            keyboard.globe.isHidden = !needsInputModeSwitchKey
            keyboard.setNeedsLayout()
        }
    }
}
