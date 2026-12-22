import UIKit
import SwiftUI
import SICore

@MainActor
final class KeyboardViewController: UIInputViewController {
    private let keyboard = KeyboardView()
    private let learning = PersonalLearning.shared
    private var panel: UIHostingController<LearningPanel>?
    private var document: UUID?
    private var loading: Task<Void, Never>?
    private var height: NSLayoutConstraint?
    private var writing = false
    private var profileReady = false

    override func viewDidLoad() {
        super.viewDidLoad()
        keyboard.session.validDocument = { [weak self] in
            guard let self else { return false }
            return self.document == self.textDocumentProxy.documentIdentifier
        }
        keyboard.session.precedingText = { [weak self] in
            guard let self, self.textDocumentProxy.isSecureTextEntry != true else { return nil }
            return self.textDocumentProxy.documentContextBeforeInput
        }
        keyboard.session.allowsSuggestions = { [weak self] in
            guard let self, self.profileReady, self.textDocumentProxy.isSecureTextEntry != true else { return false }
            return self.textDocumentProxy.selectedText?.isEmpty != false
        }
        keyboard.session.insert = { [weak self] text in
            guard let self else { return }
            self.writing = true
            self.textDocumentProxy.insertText(text)
            self.writing = false
        }
        keyboard.session.erase = { [weak self] in
            guard let self else { return }
            self.writing = true
            self.textDocumentProxy.deleteBackward()
            self.writing = false
        }
        keyboard.session.didConfirm = { [weak self] commit in
            guard let self, self.keyboard.session.validDocument(), self.textDocumentProxy.isSecureTextEntry != true else { return }
            self.learning.record(commit)
        }
        keyboard.globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        keyboard.bar.learning.addTarget(self, action: #selector(showLearning), for: .touchUpInside)
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboard)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            keyboard.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            keyboard.topAnchor.constraint(equalTo: guide.topAnchor),
            keyboard.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        height = view.heightAnchor.constraint(equalToConstant: KeyboardView.height(compact: false))
        height?.priority = .defaultHigh
        height?.isActive = true
        observeLearning()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        changeDocument()
        loading?.cancel()
        loading = Task { [weak self] in
            do {
                let profile = try await KeyboardProfileStore.shared.read()
                guard let self, !Task.isCancelled else { return }
                self.keyboard.profileError = nil
                self.profileReady = true
                self.keyboard.apply(profile, memory: self.currentMemory)
                self.keyboard.session.refreshSuggestions()
            } catch {
                guard !Task.isCancelled else { return }
                self?.keyboard.apply(KeyboardProfile())
                self?.keyboard.profileError = "Open SIInput to load settings"
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        loading?.cancel()
        profileReady = false
        document = nil
        closeLearning()
        keyboard.reset()
    }

    private var currentMemory: ApplicationMemorySnapshot {
        textDocumentProxy.isSecureTextEntry == true ? .empty : learning.snapshot
    }

    private func observeLearning() {
        withObservationTracking {
            _ = learning.snapshot
            _ = learning.error
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.keyboard.apply(self.keyboard.session.profile, memory: self.currentMemory)
                self.keyboard.learningError = self.learning.error
                self.observeLearning()
            }
        }
    }

    private func changeDocument() {
        closeLearning()
        keyboard.reset()
        document = textDocumentProxy.documentIdentifier
        keyboard.returnKeyType = textDocumentProxy.returnKeyType ?? .default
        keyboard.apply(keyboard.session.profile, memory: currentMemory)
        keyboard.session.refreshSuggestions()
    }

    override func textWillChange(_ textInput: UITextInput?) {
        if !writing { keyboard.reset() }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        if document != textDocumentProxy.documentIdentifier { changeDocument() }
        keyboard.returnKeyType = textDocumentProxy.returnKeyType ?? .default
        if !writing { keyboard.session.refreshSuggestions() }
    }

    override func selectionWillChange(_ textInput: UITextInput?) {
        if !writing { keyboard.reset() }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        if !writing { keyboard.session.refreshSuggestions() }
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        height?.constant = KeyboardView.height(compact: traitCollection.verticalSizeClass == .compact)
        if keyboard.globe.isHidden == needsInputModeSwitchKey {
            keyboard.globe.isHidden = !needsInputModeSwitchKey
            keyboard.setNeedsLayout()
        }
    }

    @objc private func showLearning() {
        guard panel == nil, keyboard.session.input.buffer.isEmpty else { return }
        let host = UIHostingController(rootView: LearningPanel(language: keyboard.session.profile.displayLanguage, learning: learning) { [weak self] in
            self?.closeLearning()
        })
        panel = host
        addChild(host)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        keyboard.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: keyboard.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: keyboard.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: keyboard.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: keyboard.bottomAnchor)
        ])
        host.didMove(toParent: self)
    }

    private func closeLearning() {
        panel?.willMove(toParent: nil)
        panel?.view.removeFromSuperview()
        panel?.removeFromParent()
        panel = nil
    }
}
