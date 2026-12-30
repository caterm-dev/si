import UIKit
import SwiftUI
import SICore

@MainActor
final class KeyboardViewController: UIInputViewController {
    private let keyboard = KeyboardView()
    private let learning = PersonalLearning.shared
    private let sentences = KeyboardSentenceLearning.shared
    private let emojiPreferences = EmojiPreferences.shared
    // Keep only transient identifiers. Switching between protected fields must not re-enable either.
    private var excludedDocuments = Set<UUID>()
    private var panel: UIHostingController<LearningPanel>?
    private var isPresented = false
    private var document: UUID?
    private var loading: Task<Void, Never>?
    private var height: NSLayoutConstraint?
    private var writing = false
    private var profileReady = false
    private let noticeKey = "sentenceLearning.noticeShown"

    override func viewDidLoad() {
        super.viewDidLoad()
        keyboard.session.validDocument = { [weak self] in
            self?.hasCurrentDocument == true
        }
        keyboard.allowsKeyFeedback = { [weak self] in self?.hasFullAccess == true }
        keyboard.emojiUsage = { [weak self] in
            guard let self, self.hasCurrentDocument, self.textDocumentProxy.isSecureTextEntry != true else { return nil }
            return self.emojiPreferences.usage
        }
        keyboard.saveEmojiUsage = { [weak self] usage in
            guard let self, self.hasCurrentDocument, self.textDocumentProxy.isSecureTextEntry != true else { return }
            self.emojiPreferences.save(usage)
        }
        keyboard.session.precedingText = { [weak self] in
            guard let self, self.textDocumentProxy.isSecureTextEntry != true else { return nil }
            return self.textDocumentProxy.documentContextBeforeInput
        }
        keyboard.session.followingText = { [weak self] in
            guard let self, self.hasCurrentDocument, self.textDocumentProxy.isSecureTextEntry != true else { return nil }
            return self.textDocumentProxy.documentContextAfterInput
        }
        keyboard.session.allowsSuggestions = { [weak self] in
            guard let self, self.profileReady, self.textDocumentProxy.isSecureTextEntry != true else { return false }
            return self.textDocumentProxy.selectedText?.isEmpty != false
        }
        keyboard.session.insert = { [weak self] text in
            // UIKit replaces the active marked range on insertion.
            self?.write { $0.insertText(text) }
        }
        keyboard.session.setMarkedText = { [weak self] text, selection in
            self?.write { proxy in
                guard proxy.isSecureTextEntry != true else { return }
                proxy.setMarkedText(text, selectedRange: selection)
                if text.isEmpty { proxy.unmarkText() }
            }
        }
        keyboard.session.erase = { [weak self] in
            self?.write { $0.deleteBackward() }
        }
        keyboard.session.moveDocumentCaret = { [weak self] offset in
            self?.write { $0.adjustTextPosition(byCharacterOffset: offset) }
        }
        keyboard.session.didConfirm = { [weak self] commit in
            guard let self, self.keyboard.session.validDocument(), self.textDocumentProxy.isSecureTextEntry != true else { return }
            self.learning.record(commit)
        }
        keyboard.session.sentenceModel = { [weak self] in
            guard let self, self.allowsSentenceLearning else { return nil }
            return self.sentences.model
        }
        keyboard.session.excludeFromSentenceLearning = { [weak self] in
            guard let self, let document = self.document else { return }
            self.excludedDocuments.insert(document)
        }
        keyboard.session.willReturn = { [weak self] in
            guard let self, let current = self.document else { return }
            self.sentences.recordReturn {
                self.document == current && self.allowsSentenceLearning &&
                    self.textDocumentProxy.selectedText?.isEmpty != false
            } precedingText: {
                self.textDocumentProxy.documentContextBeforeInput
            }
        }
        keyboard.globe.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        keyboard.bar.learning.addTarget(self, action: #selector(showLearning), for: .touchUpInside)
        keyboard.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(keyboard)
        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            keyboard.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            keyboard.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
            // The candidate strip supplies its own top spacing inside the keyboard surface.
            keyboard.topAnchor.constraint(equalTo: view.topAnchor),
            keyboard.bottomAnchor.constraint(equalTo: guide.bottomAnchor)
        ])
        height = view.heightAnchor.constraint(equalToConstant: KeyboardView.height(compact: false))
        height?.priority = .defaultHigh
        height?.isActive = true
        observeLearning()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        isPresented = true
        refreshDocument()
        loading?.cancel()
        loading = Task { [weak self] in
            do {
                let profile = try await KeyboardProfileStore.shared.read()
                guard let self, !Task.isCancelled else { return }
                self.keyboard.profileError = nil
                self.profileReady = true
                self.refreshDocument()
                self.keyboard.apply(profile, memory: self.currentMemory)
                self.view.setNeedsLayout()
                self.showNoticeIfNeeded()
                self.keyboard.session.refreshSuggestions()
            } catch {
                guard !Task.isCancelled else { return }
                self?.keyboard.apply(KeyboardProfile())
                self?.keyboard.profileError = "Open SIInput to load settings"
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshDocument()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        keyboard.session.trimCaches()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isPresented = false
        loading?.cancel()
        profileReady = false
        document = nil
        keyboard.bar.showsLearningNotice = false
        closeLearning()
        keyboard.reset()
    }

    private var hasCurrentDocument: Bool {
        guard isPresented, let document else { return false }
        return document == SIKeyboardDocumentID(self)
    }

    private func write(_ edit: (any UITextDocumentProxy) -> Void) {
        guard hasCurrentDocument else { return }
        writing = true
        defer { writing = false }
        edit(textDocumentProxy)
    }

    private var currentMemory: ApplicationMemorySnapshot {
        guard hasCurrentDocument, textDocumentProxy.isSecureTextEntry != true else { return .empty }
        return learning.snapshot
    }

    private func showNoticeIfNeeded() {
        guard profileReady, sentences.enabled, !sentences.busy, sentences.error == nil,
              !UserDefaults.standard.bool(forKey: noticeKey) else { return }
        keyboard.bar.showsLearningNotice = true
        UserDefaults.standard.set(true, forKey: noticeKey)
    }

    private var allowsSentenceLearning: Bool {
        guard profileReady, let document, !excludedDocuments.contains(document), hasCurrentDocument,
              textDocumentProxy.isSecureTextEntry != true else { return false }
        let sensitive: [UITextContentType] = [.password, .newPassword, .oneTimeCode, .creditCardNumber,
                                              .creditCardSecurityCode, .username, .emailAddress, .URL]
        if let type = textDocumentProxy.textContentType ?? nil, sensitive.contains(type) { return false }
        return textDocumentProxy.keyboardType != .emailAddress && textDocumentProxy.keyboardType != .URL
    }

    private func observeLearning() {
        withObservationTracking {
            _ = learning.snapshot
            _ = learning.error
            _ = sentences.error
            _ = sentences.busy
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                // Learning can finish before the extension has a host document.
                if self.hasCurrentDocument {
                    self.keyboard.apply(self.keyboard.session.profile, memory: self.currentMemory)
                }
                self.keyboard.learningError = self.learning.error ?? self.sentences.error
                self.showNoticeIfNeeded()
                self.observeLearning()
            }
        }
    }

    private func refreshDocument() {
        guard isPresented else { return }
        let current = SIKeyboardDocumentID(self)
        if current != document {
            document = current
            closeLearning()
            keyboard.reset()
            keyboard.apply(keyboard.session.profile, memory: currentMemory)
        }
        guard current != nil else { return }
        keyboard.returnKeyType = textDocumentProxy.returnKeyType ?? .default
        if !writing && !keyboard.isMovingCaret { keyboard.session.refreshSuggestions() }
    }

    override func textWillChange(_ textInput: UITextInput?) {
        if !writing && !(keyboard.isMovingCaret && hasCurrentDocument) { keyboard.reset() }
    }

    override func textDidChange(_ textInput: UITextInput?) {
        refreshDocument()
    }

    override func selectionWillChange(_ textInput: UITextInput?) {
        // Proxy selection notifications can arrive after the synchronous write.
        // Keep this touch alive while it still belongs to the same document.
        if !writing && !(keyboard.isMovingCaret && hasCurrentDocument) { keyboard.reset() }
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        refreshDocument()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        height?.constant = KeyboardView.height(compact: traitCollection.verticalSizeClass == .compact,
                                              layout: keyboard.session.layout)
        if keyboard.globe.isHidden == needsInputModeSwitchKey {
            keyboard.globe.isHidden = !needsInputModeSwitchKey
            keyboard.setNeedsLayout()
        }
    }

    @objc private func showLearning() {
        guard panel == nil, keyboard.session.buffer.isEmpty else { return }
        keyboard.bar.showsLearningNotice = false
        let host = UIHostingController(rootView: LearningPanel(language: keyboard.session.profile.displayLanguage,
                                                               learning: learning, sentences: sentences) { [weak self] in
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
