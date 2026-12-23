import AppKit
import InputMethodKit
import Carbon

// InputMethodKit resolves this stable Objective-C name from Info.plist.
@MainActor
@objc(SIInputController)
// The legacy superclass is not Sendable. All mutable state remains main-actor isolated.
final class SIInputController: IMKInputController, @unchecked Sendable {
    private var session = InputSession(engine: CandidateEngine(usesCoverageAdjustedOrder: false), candidateGeneration: .deferred)
    private let candidateWorker = CandidateGenerationWorker()
    private weak var candidateClient: (any IMKTextInput)?
    private var quickCommand: (command: QuickCommand, result: String, generation: UInt64)?

    private var commandCandidate: InputCandidate? {
        session.wordEditing == nil ? currentCandidate : nil
    }

    private var selectedCommand: QuickCommand? {
        TabAction.command(for: commandCandidate, input: session.buffer, commands: LanguageSettings.shared.quickCommands)
    }

    private func dismissQuickCommand() {
        quickCommand = nil
        candidatePanel.list.showQuickCommand(nil)
    }

    private func commitQuickCommand(to client: any IMKTextInput) {
        guard let preview = quickCommand, candidatePanel.ownsPresentation,
              (candidateClient as AnyObject?) === (client as AnyObject),
              configureSession(for: client), quickCommand != nil,
              !IsSecureEventInputEnabled(), selectedCommand == preview.command,
              LanguageSettings.shared.configurationGeneration == preview.generation else {
            dismissQuickCommand()
            return
        }
        dismissQuickCommand()
        candidateWorker.cancel()
        session.reset()
        session.breakContext()
        // This is a local command result, not a lexical confirmation or learning event.
        let bundleID = applicationID
        guard insert(preview.result, into: client), preview.command == .pwd else { return }
        let password = preview.result
        Task {
            let name = bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.localizedName }
            do {
                try await NoteStore.shared.appendGeneratedPassword(password, applicationName: name ?? bundleID)
            } catch {
                PasswordSaveWarning.show()
            }
        }
    }

    private var selection = CandidateSelection()
    private var markedTextState = MarkedTextState()
    private var chinesePunctuation = ChinesePunctuation()
    private var presentationRevision: UInt64 = 0
    private var candidatePlacementRevision: UInt64 = 0
    private var explicitlyNavigated = false
    private weak var memoryClient: (any IMKTextInput)?
    private var applicationID: String?
    private var editingNote = false
    private var memoryGeneration: UInt64?
    private var memoryLanguageGeneration: UInt64?
    private var sessionContextGeneration: UInt64 = 0
    private var keyEventGeneration: UInt64 = 0
    private var modifierTap = ModifierTap()
    private weak var modifierTapClient: AnyObject?

    // These are the same main-thread IMK UI callbacks as handle(_:client:).
    nonisolated override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask([.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                  .otherMouseDown, .leftMouseDragged, .rightMouseDragged,
                                  .otherMouseDragged, .scrollWheel]).rawValue)
    }

    private lazy var candidatePanel: CandidatePanel = {
        let panel = CandidatePanel()
        panel.list.onQuickCommand = { [weak self] in
            guard let self, let client = self.client() else { return }
            self.commitQuickCommand(to: client)
        }
        panel.editor.onChoice = { [weak self] revision, index in
            self?.editFromMouse(revision) { $0.choose(index) }
        }
        panel.editor.onBlock = { [weak self] revision, block in
            self?.editFromMouse(revision) { $0.select(block) }
        }
        panel.onLosePresentation = { [weak self] in
            guard let self else { return }
            self.dismissQuickCommand()
            self.presentationRevision &+= 1
            self.markedTextState.resetCandidateStart()
            self.session.setPrecedingText(nil)
            self.session.cancelCandidateGeneration()
            self.candidateWorker.cancel()
        }
        panel.onInterfaceLanguageChange = { [weak self] in
            guard let self, !self.candidatePanel.list.isUpdatingCandidates else { return }
            if self.session.wordEditing != nil { self.renderWords(); return }
            // Refresh presentation only; language changes must not read the host,
            // regenerate candidates or move selection.
            self.candidatePanel.render(selection: self.selection)
        }
        panel.onCandidateAppearanceChange = { [weak self] in
            guard let self, !self.candidatePanel.list.isUpdatingCandidates,
                  let anchor = self.markedTextState.candidateStart else { return }
            if self.session.wordEditing != nil { self.renderWords(); return }
            // Refit the existing results without conversion or another host read.
            self.candidatePanel.fit(selection: &self.selection, at: anchor)
        }
        panel.list.onSelect = { [weak self] id in
            guard let self, self.candidatePanel.ownsPresentation,
                  !self.candidatePanel.list.isUpdatingCandidates, let client = self.client() else { return }
            guard self.configureSession(for: client) else {
                self.update(client)
                return
            }
            guard !self.candidatePanel.list.isUpdatingCandidates,
                  self.session.pendingCandidateRequest == nil || self.session.hasCandidatePreview,
                  let candidate = self.session.candidates.first(where: { $0.id == id }) else { return }
            self.session.endWordEditing()
            self.candidatePanel.endEditingWords()
            self.commitCandidate(candidate, to: client)
        }
        panel.list.onToggleExpansion = { [weak self] in
            guard let self, self.candidatePanel.ownsPresentation, self.session.wordEditing == nil,
                  let client = self.client() else { return }
            guard self.configureSession(for: client) else { return }
            self.dismissQuickCommand()
            self.setCandidateListExpanded(!self.selection.isExpanded, to: client)
        }
        return panel
    }()

    // InputMethodKit's Objective-C callbacks have no actor annotations. Its UI callbacks
    // arrive on the main thread; bridge that boundary explicitly for Swift 6.
    nonisolated override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        nonisolated(unsafe) let mainEvent = event
        nonisolated(unsafe) let mainClient = sender
        return MainActor.assumeIsolated { handleOnMain(mainEvent, client: mainClient) }
    }

    private func handleOnMain(_ event: NSEvent!, client sender: Any!) -> Bool {
        // Remember ownership before conversion or host callbacks can dismiss the card.
        // A failed editing/confirmation attempt must not turn this Tab into host navigation.
        let ownsTab = event.map { candidatePanel.ownsTab($0) } == true
            && (candidateClient as AnyObject?) === (sender as AnyObject?)
            && !IsSecureEventInputEnabled()
            && !ControlInputFocus.shared.usesDirectInput(in: applicationID)
        let handled = processOnMain(event, client: sender)
        return handled || (ownsTab && !ControlInputFocus.shared.usesDirectInput(in: applicationID))
    }

    private func processOnMain(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event, let client = sender as? any IMKTextInput else {
            modifierTap = ModifierTap()
            return false
        }
        let settings = LanguageSettings.shared
        if modifierTapClient !== client as AnyObject {
            modifierTap = ModifierTap()
            modifierTapClient = client as AnyObject
        }
        if IsSecureEventInputEnabled() {
            modifierTap.cancel()
            chinesePunctuation = ChinesePunctuation()
        }
        let isKeyboardEvent = [.keyDown, .keyUp, .flagsChanged].contains(event.type)
        let tapped = !IsSecureEventInputEnabled() && modifierTap.handle(type: event.type,
            keyCode: isKeyboardEvent ? event.keyCode : 0, modifiers: event.modifierFlags,
            timestamp: event.timestamp, shortcut: settings.directInputShortcut, mouseButtons: NSEvent.pressedMouseButtons,
            shortcutGeneration: settings.directInputShortcutGeneration)
        if event.type == .flagsChanged {
            if tapped { _ = toggleEnglishMode(for: client) }
            // Modifier presses and releases always remain available to the host.
            return false
        }
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
            if session.buffer.isEmpty { chinesePunctuation = ChinesePunctuation() }
            handleCompositionClick(event, client: client)
            return false
        }
        guard event.type == .keyDown else { return false }
        AppLearningContext.shared.update(client)
        keyEventGeneration &+= 1
        let keyGeneration = keyEventGeneration
        // Check before the passthrough guard so the shortcut can restore conversion too.
        if settings.directInputShortcut.matches(keyCode: event.keyCode, modifiers: event.modifierFlags),
           !IsSecureEventInputEnabled(), let identifier = client.bundleIdentifier(), !identifier.isEmpty {
            if !event.isARepeat { _ = toggleEnglishMode(for: client) }
            return true
        }
        candidatePanel.claimPresentation()
        let previousCandidates = session.candidates
        guard configureSession(for: client) else { return false }
        if previousCandidates != session.candidates { update(client) }
        guard keyGeneration == keyEventGeneration, candidatePanel.ownsPresentation,
              (memoryClient as AnyObject?) === (client as AnyObject) else { return false }

        if session.buffer.isEmpty, settings.punctuationConfiguration.defaultStyle == .smart {
            switch event.keyCode {
            case 36, 48, 51, 76, 115, 116, 117, 119, 121, 123...126:
                // A host edit or move can detach the caret from a pending opener.
                chinesePunctuation = ChinesePunctuation()
            default: break
            }
        }
        let isLearningReturn = ReturnFieldLearning.matches(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                           isRepeat: event.isARepeat)
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            commitLiteral(to: client)
            if isLearningReturn { recordReturnFieldLearning(from: client, keyGeneration: keyGeneration) }
            return false
        }

        if let handled = handleTab(event, client: client) { return handled }
        if quickCommand != nil {
            dismissQuickCommand()
            refreshCandidatePanel(to: client)
            if event.keyCode == 53 { return true }
        }

        session.cancelPendingWordTab()
        if session.wordEditing != nil, handleWordKey(event, client: client) { return true }

        if !session.buffer.isEmpty,
           CandidateSelection.action(keyCode: event.keyCode, characters: event.characters) != nil {
            guard resolveCandidateAction(for: client) else { return false }
        }
        if !session.buffer.isEmpty,
           let action = CandidateSelection.action(keyCode: event.keyCode, characters: event.characters,
                                                  pageSize: selection.visiblePageSize, isExpanded: selection.isExpanded) {
            switch action {
            case .expand: setCandidateListExpanded(true, to: client)
            case .navigate(let navigation): moveCandidateSelection(navigation, to: client)
            case .choose(let number): commitCandidate(selection.candidate(number: number), to: client)
            }
            return true
        }

        switch event.keyCode {
        case 51: // Delete
            guard !session.buffer.isEmpty else { session.breakContext(); return false }
            session.deleteBackward()
            update(client)
            return true
        case 117: // Forward Delete
            guard !session.buffer.isEmpty else { session.breakContext(); return false }
            session.deleteForward()
            update(client)
            return true
        case 53: // Escape
            guard !session.buffer.isEmpty else { session.breakContext(); return false }
            session.reset()
            update(client)
            return true
        case 36, 76: // Return / keypad Enter: preserve the original spelling.
            guard !session.buffer.isEmpty else {
                if isLearningReturn { recordReturnFieldLearning(from: client, keyGeneration: keyGeneration) }
                session.breakContext()
                return false
            }
            commitLiteral(to: client)
            return true
        case 49: // Space
            guard !session.buffer.isEmpty else { return false }
            guard resolveCandidateAction(for: client) else { return false }
            acceptCandidate(currentCandidate, to: client)
            return true
        case 115, 119: // Home / End
            guard !session.buffer.isEmpty else { session.breakContext(); return false }
            if event.keyCode == 115 { session.moveToStart() } else { session.moveToEnd() }
            update(client)
            return true
        case 123, 124, 125, 126, 116, 121: // Navigation outside composition belongs to the host.
            session.breakContext()
            return false
        default:
            break
        }

        guard let text = event.characters, !text.isEmpty else { return false }
        if text.unicodeScalars.allSatisfy({ CharacterSet.letters.contains($0) && $0.isASCII })
            || (text == "'" && !session.buffer.isEmpty) {
            return append(text, to: client)
        }
        let punctuation = LanguageSettings.shared.punctuationBehavior
        let punctuationConfiguration = LanguageSettings.shared.punctuationConfiguration
        if session.buffer.isEmpty, PunctuationSymbol(rawValue: text) != nil {
            session.breakContext()
            guard !IsSecureEventInputEnabled() else { return false }
            var before: String?
            if punctuationConfiguration.style(for: text) == .smart, !editingNote {
                guard let capture = readBoundary(for: client, presentation: nil) else { return false }
                before = capture.text
                if before == "" { chinesePunctuation = ChinesePunctuation() }
            }
            guard let replacement = chinesePunctuation.replacement(for: text, configuration: punctuationConfiguration,
                                                                   before: before) else { return false }
            insert(replacement, into: client)
            return true
        }
        if !session.buffer.isEmpty, CompositionBoundary.keepsInComposition(text: text, behavior: punctuation) {
            session.append(text)
            update(client)
            return true
        }
        if !session.buffer.isEmpty, punctuation != .asTyped {
            guard resolveCandidateAction(for: client) else { return false }
        }
        let selected = currentCandidate
        let behavior: PunctuationBehavior = IsSecureEventInputEnabled() && punctuation == .smart
            ? .confirmCandidate : punctuation
        let boundary = CompositionBoundary.resolve(text: text, selected: selected, explicitlySelected: explicitlyNavigated,
                                                   behavior: behavior, punctuation: &chinesePunctuation,
                                                   configuration: punctuationConfiguration)
        if let candidate = boundary.candidate {
            let commit = session.commitResult(candidate, reason: .passthrough)
            apply(commit, suffix: boundary.replacement ?? "", to: client)
            session.breakContext()
            return boundary.replacement != nil
        }
        if !session.buffer.isEmpty, boundary.continuesComposition {
            session.append(text)
            update(client)
            return true
        }
        commitLiteral(to: client)
        return false
    }

    /// Quick commands, word editing and visible-window consumption share this entry.
    /// Returning nil leaves non-Tab events and hidden-window boundary handling alone.
    private func handleTab(_ event: NSEvent, client: any IMKTextInput) -> Bool? {
        let settings = LanguageSettings.shared
        func resolveTab() -> TabAction? {
            TabAction.resolve(event, input: session.buffer, candidate: commandCandidate,
                commands: settings.quickCommands, hasCommandPreview: quickCommand != nil,
                wordEditingEnabled: settings.wordEditingEnabled,
                candidatesVisible: candidatePanel.ownsPresentation && candidatePanel.isVisible,
                secureInput: IsSecureEventInputEnabled())
        }
        guard var action = resolveTab() else { return nil }
        // A provisional literal can give way to a different highlighted candidate.
        if case .previewCommand = action, session.pendingCandidateRequest != nil {
            guard resolveCandidateAction(for: client) else { return true }
            action = resolveTab() ?? .holdCandidates
        }
        switch action {
        case .previewCommand(let command):
            // A pending word query must never reopen its bubble over a command preview.
            session.endWordEditing()
            candidatePanel.endEditingWords()
            selection.setExpanded(false)
            let result = settings.quickCommands.generate(command)
            quickCommand = (command, result, settings.configurationGeneration)
            candidatePanel.list.showQuickCommand(result, isPassword: command == .pwd)
            refreshCandidatePanel(to: client)
        case .commitCommand:
            session.endWordEditing()
            candidatePanel.endEditingWords()
            commitQuickCommand(to: client)
        case .editWord(let backwards):
            dismissQuickCommand()
            _ = session.handleWordTab(candidate: currentCandidate, backwards: backwards)
            if session.wordEditing != nil { presentWords(to: client) }
            else {
                refreshCandidatePanel(to: client)
                scheduleCandidateGeneration(for: client)
            }
        case .holdCandidates:
            if quickCommand != nil {
                dismissQuickCommand()
                refreshCandidatePanel(to: client)
            }
        case .ignoreRepeat:
            break
        }
        return true
    }

    private func editFromMouse(_ revision: UUID, change: (inout WordEditing) -> Void) {
        guard candidatePanel.ownsPresentation, candidatePanel.editing, let client = client(),
              (candidateClient as AnyObject?) === (client as AnyObject), configureSession(for: client),
              session.wordEditing?.revision == revision, !IsSecureEventInputEnabled() else { return }
        session.changeWord(change)
        presentWords(to: client)
    }

    private func handleWordKey(_ event: NSEvent, client: any IMKTextInput) -> Bool {
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        case 123 where shift, 124 where shift:
            session.changeWord { $0.resize(by: event.keyCode == 123 ? -1 : 1) }
        case 49:
            acceptCandidate(currentCandidate, to: client)
            return true
        case 53:
            session.endWordEditing()
            candidatePanel.endEditingWords()
            refreshCandidatePanel(to: client)
            return true
        default:
            guard let action = CandidateSelection.action(keyCode: event.keyCode, characters: event.characters,
                                                        isExpanded: true) else {
                session.endWordEditing()
                candidatePanel.endEditingWords()
                refreshCandidatePanel(to: client)
                return false
            }
            // Like whole-input confirmation, an immediate digit must target the latest query.
            if let request = session.wordRequest {
                guard session.acceptWords(request.generate()) else { return true }
                renderWords()
            }
            let size = candidatePanel.editor.pageSize
            session.changeWord { edit in
                switch action {
                case .choose(let number):
                    if number <= size { edit.choose(edit.selected / size * size + number - 1) }
                case .navigate(.column(let delta)): edit.navigate(by: delta)
                case .navigate(.row(let delta)), .navigate(.page(let delta)): edit.navigate(by: delta * size)
                case .expand: break
                }
            }
        }
        presentWords(to: client)
        return true
    }

    private func renderWords() {
        guard let edit = session.wordEditing, let anchor = markedTextState.candidateStart else { return }
        candidatePanel.showWords(edit, anchor: anchor, clientLevel: candidatePanel.level.rawValue)
    }

    private func presentWords(to client: any IMKTextInput) {
        if markedTextState.candidateStart == nil {
            positionCandidatePanel(for: client, revision: presentationRevision, placementRevision: candidatePlacementRevision)
        } else { renderWords() }
        guard let request = session.wordRequest else { return }
        candidateWorker.submit(request) { [weak self, weak client] result in
            guard let self, let client, self.session.wordRequest?.id == request.id,
                  (self.client() as AnyObject?) === (client as AnyObject), self.candidatePanel.ownsPresentation,
                  (self.candidateClient as AnyObject?) === (client as AnyObject),
                  self.configureSession(for: client) else { return }
            if self.session.acceptWords(result) { self.renderWords() }
            else if self.session.wordEditing == nil { self.update(client) }
        }
    }

    @discardableResult
    private func toggleEnglishMode(for client: any IMKTextInput) -> Bool {
        guard !IsSecureEventInputEnabled(), let identifier = client.bundleIdentifier(), !identifier.isEmpty,
              (self.client() as AnyObject?) === (client as AnyObject) else { return false }
        keyEventGeneration &+= 1
        modifierTap.cancel()
        prepareApplicationMemory(for: client)
        if LanguageSettings.shared.rememberControlInput {
            ControlInputFocus.shared.toggle()
        } else {
            LanguageSettings.shared.togglePassthrough(for: identifier)
        }
        _ = configureSession(for: client)
        session.breakContext()
        return true
    }

    /// Expanding recognizedEvents disables IMK's default outside-marked-text click commit.
    /// Reproduce that behavior without consuming the click or reading field contents.
    private func handleCompositionClick(_ event: NSEvent, client: any IMKTextInput) {
        guard !session.buffer.isEmpty, !IsSecureEventInputEnabled(), configureSession(for: client) else { return }
        let revision = presentationRevision
        let generation = keyEventGeneration
        let configuration = LanguageSettings.shared.configurationGeneration
        let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
        if candidatePanel.editing && (candidatePanel.frame.contains(point) || candidatePanel.editor.frame.contains(point)) {
            return
        }
        var inside = ObjCBool(false)
        let index = client.characterIndex(for: point, tracking: Int(kIMKNearestBoundaryMode), inMarkedRange: &inside)
        guard index != NSNotFound, index >= 0, !inside.boolValue,
              revision == presentationRevision, generation == keyEventGeneration,
              configuration == LanguageSettings.shared.configurationGeneration,
              (self.client() as AnyObject?) === (client as AnyObject),
              !IsSecureEventInputEnabled(), !ControlInputFocus.shared.usesDirectInput(in: applicationID) else { return }
        commitLiteral(to: client)
    }

    private func append(_ text: String, to client: any IMKTextInput) -> Bool {
        if session.buffer.isEmpty, !refreshPrecedingText(for: client) { return false }
        session.append(text)
        update(client)
        return true
    }

    private func recordReturnFieldLearning(from client: any IMKTextInput, keyGeneration: UInt64) {
        let learning = SentenceLearningSettings.shared
        let languages = LanguageSettings.shared
        guard !editingNote, learning.canRecord, let app = applicationID, !ControlInputFocus.shared.usesDirectInput(in: app) else { return }
        let learningGeneration = learning.generation
        let languageGeneration = languages.configurationGeneration
        let revision = presentationRevision
        func isCurrent() -> Bool {
            let activeClient = self.client()
            return (activeClient as AnyObject?) === (client as AnyObject)
                && !self.editingNote && self.ownsReturnField(client, application: app) && self.presentationRevision == revision
                && self.keyEventGeneration == keyGeneration && learning.canRecord
                && learning.generation == learningGeneration && languages.configurationGeneration == languageGeneration
                && !ControlInputFocus.shared.usesDirectInput(in: app)
        }
        guard let text = readReturnField(from: client, isCurrent: isCurrent), isCurrent(), !text.isEmpty else { return }
        learning.recordReturnField(text, expectedGeneration: learningGeneration)
    }

    private func ownsReturnField(_ client: any IMKTextInput, application: String) -> Bool {
        applicationID == application && candidatePanel.ownsPresentation
            && (memoryClient as AnyObject?) === (client as AnyObject)
    }

    private func readReturnField(from client: any IMKTextInput, isCurrent: () -> Bool) -> String? {
        ReturnFieldLearning.read(isCurrent: isCurrent, selection: { client.selectedRange() },
                                 markedRange: { client.markedRange() },
                                 text: { client.attributedSubstring(from: $0)?.string },
                                 textWithActualRange: { range in
            var actual = NSRange(location: NSNotFound, length: 0)
            guard let text = client.string(from: range, actualRange: &actual) else { return nil }
            return (text, actual)
        })
    }

    /// A stale context read must not pass through a still-current composition key.
    private func refreshPrecedingText(for client: any IMKTextInput) -> Bool {
        let revision = presentationRevision
        let keyGeneration = keyEventGeneration
        let contextGeneration = sessionContextGeneration
        let languages = LanguageSettings.shared
        let languageGeneration = languages.configurationGeneration
        let app = applicationID
        let buffer = session.buffer
        let cursor = session.cursor
        let secure = IsSecureEventInputEnabled()
        func unchanged() -> Bool {
            keyGeneration == keyEventGeneration && contextGeneration == sessionContextGeneration
                && candidatePanel.ownsPresentation && (memoryClient as AnyObject?) === (client as AnyObject)
                && session.buffer.utf8.elementsEqual(buffer.utf8) && session.cursor == cursor
        }
        func canContinue() -> Bool {
            unchanged() && (self.client() as AnyObject?) === (client as AnyObject)
                && unchanged() && app == applicationID && languageGeneration == languages.configurationGeneration
                && !ControlInputFocus.shared.usesDirectInput(in: app) && !languages.enabledLanguages.isEmpty
                && secure == IsSecureEventInputEnabled()
        }
        func isCurrent() -> Bool {
            canContinue() && revision == presentationRevision && app != nil && !secure && !editingNote
        }
        guard let capture = PrecedingTextReader.capture(isCurrent: isCurrent, canContinue: canContinue,
            selection: { client.selectedRange() }, markedRange: { client.markedRange() },
            text: { client.attributedSubstring(from: $0)?.string }) else { return false }
        // The final client validation can itself service a presentation callback.
        session.setPrecedingText(revision == presentationRevision ? capture.text : nil)
        return true
    }

    private func commitCandidate(_ candidate: InputCandidate?, to client: any IMKTextInput) {
        guard let candidate else { return }
        // Mouse selection can arrive after consent, deletion or secure-input changes without a key event.
        guard configureSession(for: client) else { return }
        guard let current = session.candidates.first(where: {
            $0.id == candidate.id && $0.isPinyinCorrection == candidate.isPinyinCorrection
                && $0.text.utf8.elementsEqual(candidate.text.utf8)
        }) else { update(client); return }
        acceptCandidate(current, to: client)
    }

    /// A missing boundary allows English fallback. A superseded key must not insert into another client.
    private func readBoundary(for client: any IMKTextInput,
                              presentation: MarkedTextPresentation?) -> PrecedingTextReader.Capture? {
        let revision = presentationRevision
        let keyGeneration = keyEventGeneration
        let contextGeneration = sessionContextGeneration
        let languages = LanguageSettings.shared
        let languageGeneration = languages.configurationGeneration
        let secure = IsSecureEventInputEnabled()
        func unchanged() -> Bool {
            revision == presentationRevision && keyGeneration == keyEventGeneration
                && contextGeneration == sessionContextGeneration && candidatePanel.ownsPresentation
                && (memoryClient as AnyObject?) === (client as AnyObject)
                && languageGeneration == languages.configurationGeneration
                && !ControlInputFocus.shared.usesDirectInput(in: applicationID) && secure == IsSecureEventInputEnabled()
        }
        func isCurrent() -> Bool {
            unchanged() && (self.client() as AnyObject?) === (client as AnyObject) && unchanged()
        }
        let boundary = secure ? nil : CandidateBoundaryReader.read(
            markedText: presentation.map { markedTextState.text ?? $0.text },
            cursorUTF16Offset: markedTextState.caretUTF16Offset ?? presentation?.cursorUTF16Offset ?? 0,
            isCurrent: isCurrent, selection: { client.selectedRange() }, markedRange: { client.markedRange() },
            textWithActualRange: { range in
                var actual = NSRange(location: NSNotFound, length: 0)
                guard let text = client.string(from: range, actualRange: &actual) else { return nil }
                return (text, actual)
            },
            text: { client.attributedSubstring(from: $0)?.string })
        guard isCurrent() else { return nil }
        return PrecedingTextReader.Capture(text: boundary)
    }

    private func acceptCandidate(_ candidate: InputCandidate?, to client: any IMKTextInput) {
        let presentation = MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor, candidates: session.candidates)
        guard let capture = readBoundary(for: client, presentation: presentation) else { return }
        let boundary = capture.text
        if let (commit, choices) = session.commitWords() {
            let spacing = CandidateSpacing(commit: commit, before: boundary)
            apply(commit, prefix: spacing.prefix, wordChoices: choices, to: client)
            return
        }
        let commit = session.commitResult(candidate, reason: selection.confirmationReason(for: candidate))
        let spacing = CandidateSpacing(commit: commit, before: boundary)
        apply(commit, prefix: spacing.prefix, to: client)
    }

    /// False means this client uses direct input. Check at every delayed commit boundary too.
    @discardableResult
    private func configureSession(for eventClient: (any IMKTextInput)? = nil) -> Bool {
        if let client = eventClient ?? client() {
            prepareApplicationMemory(for: client)
            if ControlInputFocus.shared.usesDirectInput(in: applicationID) {
                stopConversionForDirectInput(in: client)
                return false
            }
        }
        let appSettings = ApplicationMemorySettings.shared
        let userModel = SentenceLearningSettings.shared.modelForInput
        let model = AppLearningSettings.shared.modelForInput(bundle: applicationID, userModel: userModel)
        let memory = appSettings.snapshot(sentenceModel: model)
        let languages = LanguageSettings.shared
        let secureInput = IsSecureEventInputEnabled()
        if let preview = quickCommand,
           secureInput || preview.command != selectedCommand
            || preview.generation != languages.configurationGeneration
            || (candidateClient as AnyObject?) !== ((eventClient ?? client()) as AnyObject?) {
            dismissQuickCommand()
        }
        if secureInput || editingNote { session.setPrecedingText(nil) }
        session.configure(languages: languages.enabledLanguages,
                          learning: memory.learning,
                          dictionary: UserDictionary(),
                          contextGeneration: sessionContextGeneration,
                          configurationGeneration: languages.configurationGeneration,
                          applicationMemory: memory,
                          compositionLearningEnabled: !secureInput && !editingNote,
                          punctuationCandidatesEnabled: false,
                          pinyinCorrectionMode: languages.pinyinCorrectionEnabled && !secureInput ? .conservative : .off,
                          rerankingEnabled: languages.aiRankingEnabled && !secureInput)
        if secureInput || !languages.wordEditingEnabled { session.endWordEditing() }
        if session.wordEditing == nil { candidatePanel.endEditingWords() }
        session.resumeCandidateGeneration()
        return true
    }

    private func stopConversionForDirectInput(in client: any IMKTextInput) {
        dismissQuickCommand()
        chinesePunctuation = ChinesePunctuation()
        candidateWorker.cancel()
        presentationRevision &+= 1
        let spelling = session.buffer
        session.reset()
        session.releaseInactiveResources()
        candidateClient = nil
        selection.update([])
        explicitlyNavigated = false
        markedTextState.reset()
        // Preserve only the pending spelling, once, without learning or a space.
        if !spelling.isEmpty { insert(spelling, into: client) }
        else { candidatePanel.orderOut(nil) }
    }

    private func prepareApplicationMemory(for client: any IMKTextInput) {
        let sameClient = memoryClient.map { ($0 as AnyObject) === (client as AnyObject) } ?? false
        if !sameClient {
            chinesePunctuation = ChinesePunctuation()
            ControlInputFocus.shared.bind(client: client as AnyObject, application: client.bundleIdentifier()) { [weak self, weak clientObject = client as AnyObject] changed in
                guard let self, let client = clientObject as? any IMKTextInput,
                      (self.client() as AnyObject?) === (client as AnyObject) else { return }
                if changed {
                    self.modifierTap = ModifierTap()
                    self.chinesePunctuation = ChinesePunctuation()
                    // A confirmed AX field change can reuse an IMK client. Never insert old spelling into the new field.
                    self.candidateWorker.cancel()
                    self.presentationRevision &+= 1
                    self.session.reset()
                    self.selection.update([])
                    self.explicitlyNavigated = false
                    self.markedTextState.reset()
                    self.candidateClient = nil
                    self.candidatePanel.orderOut(nil)
                    self.sessionContextGeneration &+= 1
                }
                _ = self.configureSession(for: client)
            }
            session.setPrecedingText(nil)
            let identifier = client.bundleIdentifier()
            memoryClient = client
            applicationID = identifier.flatMap { $0.isEmpty ? nil : $0 }
            memoryGeneration = nil
            sessionContextGeneration &+= 1
        }
        // A delayed commit must keep the draft's privacy boundary even after focus moves.
        if !sameClient || session.buffer.isEmpty {
            editingNote = (applicationID == nil || applicationID == Bundle.main.bundleIdentifier)
                && NSApp.keyWindow is SecureNotesPanel
        }
        let settings = ApplicationMemorySettings.shared
        let languageGeneration = LanguageSettings.shared.configurationGeneration
        if let memoryGeneration, memoryGeneration != settings.generation
            || memoryLanguageGeneration != languageGeneration {
            sessionContextGeneration &+= 1
        }
        if memoryLanguageGeneration != languageGeneration { chinesePunctuation = ChinesePunctuation() }
        memoryGeneration = settings.generation
        memoryLanguageGeneration = languageGeneration
    }

    private var currentCandidate: InputCandidate? {
        selection.selected
    }

    private func setCandidateListExpanded(_ expanded: Bool, to client: any IMKTextInput) {
        guard !session.buffer.isEmpty, candidatePanel.ownsPresentation else { return }
        explicitlyNavigated = true
        selection.setExpanded(expanded)
        updateCandidateSelection(to: client)
    }

    private func moveCandidateSelection(_ navigation: CandidateSelection.Navigation, to client: any IMKTextInput) {
        guard !session.buffer.isEmpty, configureSession(for: client) else { return }
        selection.navigate(navigation)
        explicitlyNavigated = true
        updateCandidateSelection(to: client)
    }

    private func refreshCandidatePanel(to client: any IMKTextInput) {
        guard candidatePanel.ownsPresentation, markedTextState.text != nil else { return }
        // Retain the last published card while the new revision is pending.
        // Its rows are disabled until current choices replace them in place.
        guard session.pendingCandidateRequest == nil || session.hasCandidatePreview else {
            candidatePanel.holdForCandidateUpdate()
            return
        }
        let revision = presentationRevision
        candidatePlacementRevision &+= 1
        let placementRevision = candidatePlacementRevision
        guard !selection.candidates.isEmpty else {
            candidatePanel.orderOut(nil)
            return
        }
        if let anchor = markedTextState.candidateStart {
            candidatePanel.fit(selection: &selection, at: anchor)
        } else {
            candidatePanel.render(selection: selection)
        }
        // Resample after the current callback; host layout may still be pending.
        DispatchQueue.main.async { [weak self, weak client] in
            guard let self, let client else { return }
            self.positionCandidatePanel(for: client, revision: revision, placementRevision: placementRevision)
        }
    }

    private func positionCandidatePanel(for client: any IMKTextInput, revision: UInt64, placementRevision: UInt64) {
        let clientObject = client as AnyObject
        func isCurrent() -> Bool {
            revision == presentationRevision && placementRevision == candidatePlacementRevision
                && candidatePanel.ownsPresentation && !candidatePanel.list.isUpdatingCandidates && markedTextState.text != nil
                && (candidateClient as AnyObject?) === clientObject
                && !ControlInputFocus.shared.usesDirectInput(in: applicationID)
        }
        // A host call can synchronously service another IMK event. Recheck after each
        // call before using its result or making another request against the old client.
        guard isCurrent(), let activeClient = self.client(), (activeClient as AnyObject) === clientObject,
              isCurrent() else { return }
        // Query the IMK line-height rectangle at inline zero for
        // every panel update. A valid document firstRect can still be misplaced.
        let screens = NSScreen.screens.map { CandidatePlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        guard let rect = CandidateGeometryReader.read(isCurrent: isCurrent, inlineRectangle: { index in
            var rect = NSRect.zero
            _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
            return rect
        }), isCurrent() else { return }
        markedTextState.updateCandidateStart(rect, screens: screens)
        let anchor = markedTextState.candidateStart
        if let anchor {
            let clientLevel = Int(client.windowLevel())
            guard isCurrent() else { return }
            if let edit = session.wordEditing {
                candidatePanel.showWords(edit, anchor: anchor, clientLevel: clientLevel)
                return
            }
            candidatePanel.fit(selection: &selection, at: anchor)
            candidatePanel.show(at: anchor, clientLevel: clientLevel)
        } else {
            candidatePanel.orderOut(nil)
        }
    }

    nonisolated override func commitComposition(_ sender: Any!) {
        nonisolated(unsafe) let mainClient = sender
        MainActor.assumeIsolated {
            guard let client = mainClient as? any IMKTextInput ?? client() else { return }
            guard configureSession(for: client) else { return }
            commitLiteral(to: client)
        }
    }

    nonisolated override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        MainActor.assumeIsolated {
            dismissQuickCommand()
            modifierTap = ModifierTap()
            modifierTapClient = nil
            if let client = client() { AppLearningContext.shared.update(client) }
            presentationRevision &+= 1
            candidateWorker.cancel()
            session.endWordEditing()
            candidatePanel.endEditingWords()

            markedTextState.reset()
            session.setPrecedingText(nil)
            memoryClient = nil
            applicationID = nil
            candidatePanel.claimPresentation()
            if let client = client() { prepareApplicationMemory(for: client) }
        }
    }

    nonisolated override func deactivateServer(_ sender: Any!) {
        commitComposition(sender)
        MainActor.assumeIsolated {
            dismissQuickCommand()
            modifierTap = ModifierTap()
            modifierTapClient = nil
            AppLearningContext.shared.clear(client())
            ControlInputFocus.shared.unbind(client: client() as AnyObject?)
            presentationRevision &+= 1
            session.breakContext()
            session.cancelCandidateGeneration()
            candidateWorker.cancel()
            session.releaseInactiveResources()
            candidateClient = nil
            markedTextState.reset()
            candidatePanel.releasePresentation()
        }
        super.deactivateServer(sender)
    }

    nonisolated override func menu() -> NSMenu! {
        // Menu callbacks use the same IMK main-thread boundary as showPreferences.
        let state = MainActor.assumeIsolated {
            (canCheckForUpdates: (NSApplication.shared.delegate as? AppDelegate)?.updater.canCheckForUpdates ?? false,
             settingsTitle: L10n.text("SI Settings…"), notesTitle: L10n.text("Open Secure Notes"),
             updatesTitle: L10n.text("Check for Updates…"))
        }
        let menu = NSMenu(title: "SI")
        menu.autoenablesItems = false
        menu.addItem(withTitle: state.settingsTitle, action: #selector(showPreferences(_:)), keyEquivalent: "")
        menu.addItem(withTitle: state.notesTitle, action: #selector(openSecureNotes(_:)), keyEquivalent: "")
        #if DEBUG
        let exportState = MainActor.assumeIsolated {
            (title: L10n.text("Export Current App AX Data…"), enabled: !AXDataExport.shared.isExporting)
        }
        let export = menu.addItem(withTitle: exportState.title, action: #selector(exportAXData(_:)), keyEquivalent: "")
        export.isEnabled = exportState.enabled
        #endif
        // IMK dispatches menu selectors here via doCommandBySelector:commandDictionary:.
        let item = menu.addItem(withTitle: state.updatesTitle, action: #selector(checkForUpdates(_:)), keyEquivalent: "")
        item.isEnabled = state.canCheckForUpdates
        return menu
    }

    @objc nonisolated private func openSecureNotes(_ sender: Any!) {
        Task { @MainActor in NotesWindow.shared.open() }
    }

    @objc nonisolated private func checkForUpdates(_ sender: Any!) {
        // The same main-thread callback assumption as showPreferences; no client data crosses it.
        MainActor.assumeIsolated {
            (NSApplication.shared.delegate as? AppDelegate)?.updater.checkForUpdates()
        }
    }

    #if DEBUG
    @objc nonisolated private func exportAXData(_ sender: Any!) {
        // Same IMK main-thread menu callback boundary as showPreferences; AX reads run on a worker actor.
        MainActor.assumeIsolated { AXDataExport.shared.exportCurrentApplication() }
    }
    #endif

    nonisolated override func showPreferences(_ sender: Any!) {
        MainActor.assumeIsolated {
            (NSApplication.shared.delegate as? AppDelegate)?.showSettings()
        }
    }

    private func update(_ client: any IMKTextInput) {
        guard candidatePanel.ownsPresentation else { return }
        presentationRevision &+= 1
        let revision = presentationRevision
        let sameClient = candidateClient.map { ($0 as AnyObject) === (client as AnyObject) } ?? false
        if !sameClient {
            markedTextState.reset()
            candidatePanel.orderOut(nil)
        }
        candidateClient = client
        if session.pendingCandidateRequest != nil, !session.hasCandidatePreview {
            candidatePanel.holdForCandidateUpdate()
        }
        scheduleCandidateGeneration(for: client)

        let command = IsSecureEventInputEnabled() ? nil : LanguageSettings.shared.quickCommands.command(for: session.buffer)
        selection.update(session.candidates, quickCommand: command)
        explicitlyNavigated = false
        let marked = markedTextState.presentation(buffer: session.buffer, cursor: session.cursor,
            candidates: session.candidates,
            isAwaitingCandidates: session.pendingCandidateRequest != nil && !session.hasCandidatePreview)
        let markedSelection = NSRange(location: marked.cursorUTF16Offset, length: 0)
        if markedTextState.shouldSend(marked.text, selection: markedSelection) {
            // Use the system's thin, unselected underline, like native Pinyin.
            // This is a presentation style; the spelling remains uncommitted.
            let range = NSRange(location: 0, length: marked.text.utf16.count)
            let attributes = mark(forStyle: kTSMHiliteConvertedText, at: range) as? [NSAttributedString.Key: Any]
            let text = NSAttributedString(string: marked.text, attributes: attributes)
            client.setMarkedText(text, selectionRange: markedSelection,
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        // A nested key, commit or focus callback supersedes this host update.
        guard revision == presentationRevision, candidatePanel.ownsPresentation else { return }
        guard revision == presentationRevision else { return }
        selection.update(session.candidates, quickCommand: command)
        if let preview = quickCommand, selectedCommand != preview.command { dismissQuickCommand() }
        if session.buffer.isEmpty {
            markedTextState.reset()
            candidatePanel.orderOut(nil)
        } else {
            if let edit = session.wordEditing,
               let index = selection.candidates.firstIndex(where: { $0.id == edit.candidateID }) {
                selection.move(by: index - selection.selectedIndex)
            }
            refreshCandidatePanel(to: client)
            guard revision == presentationRevision, candidatePanel.ownsPresentation else { return }
            if session.wordEditing != nil { presentWords(to: client) }
        }
    }

    /// Only explicit candidate actions resolve synchronously if a result has
    /// not arrived. Ordinary edits, literal Return and cancellation never wait.
    private func resolveCandidateAction(for client: any IMKTextInput) -> Bool {
        guard session.pendingCandidateRequest != nil else { return true }
        let generation = keyEventGeneration
        let revision = presentationRevision
        session.resolveCandidates()
        let resolved = session.pendingCandidateRequest == nil
        if resolved { update(client) }
        return generation == keyEventGeneration && candidatePanel.ownsPresentation
            && presentationRevision == (resolved ? revision &+ 1 : revision)
            && (memoryClient as AnyObject?) === (client as AnyObject)
    }

    private func scheduleCandidateGeneration(for client: any IMKTextInput) {
        guard session.wordEditing == nil else { return }
        guard let request = session.pendingCandidateRequest else { candidateWorker.cancel(); return }
        candidateWorker.submit(request) { [weak self, weak client] result in
            guard let self, let client, self.candidatePanel.ownsPresentation,
                  self.session.pendingCandidateRequest?.id == request.id,
                  (self.candidateClient as AnyObject?) === (client as AnyObject),
                  (self.memoryClient as AnyObject?) === (client as AnyObject) else { return }
            let revision = self.presentationRevision
            guard (self.client() as AnyObject?) === (client as AnyObject),
                  revision == self.presentationRevision,
                  self.candidatePanel.ownsPresentation,
                  self.session.pendingCandidateRequest?.id == request.id,
                  self.configureSession(for: client) else { return }
            guard revision == self.presentationRevision,
                  (self.memoryClient as AnyObject?) === (client as AnyObject) else { return }
            if self.session.pendingCandidateRequest?.id != request.id { self.update(client); return }
            if self.session.accept(result) { self.update(client) }
            else if self.session.pendingCandidateRequest != nil { self.scheduleCandidateGeneration(for: client) }
        }
    }

    private func updateCandidateSelection(to client: any IMKTextInput) {
        presentationRevision &+= 1
        refreshCandidatePanel(to: client)
    }

    private func commitLiteral(to client: any IMKTextInput) {
        defer { session.breakContext() }
        guard !session.buffer.isEmpty else { return }
        apply(session.commitResult(reason: .literal), to: client)
    }

    @discardableResult
    private func insert(_ text: String, into client: any IMKTextInput, continuingComposition: Bool = false) -> Bool {
        dismissQuickCommand()
        presentationRevision &+= 1
        let revision = presentationRevision
        let keepsStart = continuingComposition && (candidateClient as AnyObject?) === (client as AnyObject)
        if !keepsStart { candidateClient = nil }
        // Re-mark the remainder; its next panel update samples the new inline start.
        markedTextState.reset(preservingCandidateStart: keepsStart)
        client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        guard revision == presentationRevision else { return false }
        selection.update([])
        explicitlyNavigated = false
        candidatePanel.orderOut(nil)
        return true
    }

    private func apply(_ commit: InputCommit, prefix: String = "", suffix: String = "",
                       wordChoices: [InputCommit] = [], to client: any IMKTextInput) {
        let app = applicationID
        let memory = ApplicationMemorySettings.shared
        let generation = memory.generation
        let contextGeneration = sessionContextGeneration
        let languageGeneration = LanguageSettings.shared.configurationGeneration
        let recordsVocabulary = !editingNote && memory.usesVocabulary && !IsSecureEventInputEnabled()
        var acceptedLearning = false
        defer { if !acceptedLearning { session.discardCompositionLearning() } }
        guard insert(prefix + commit.text + suffix, into: client,
                     continuingComposition: !commit.remainingInput.isEmpty) else { return }
        guard app == applicationID else { return }
        guard !ControlInputFocus.shared.usesDirectInput(in: app) else {
            configureSession(for: client)
            return
        }
        if recordsVocabulary, !editingNote,
           (memoryClient as AnyObject?) === (client as AnyObject),
           (self.client() as AnyObject?) === (client as AnyObject), contextGeneration == sessionContextGeneration,
           languageGeneration == LanguageSettings.shared.configurationGeneration, !IsSecureEventInputEnabled(),
           generation == memory.generation, memory.usesVocabulary {
            let combined = session.recordSuccessfulCommit(commit)
            memory.recordVocabulary(commit)
            for choice in wordChoices { memory.recordVocabulary(choice) }
            if let combined { memory.recordVocabulary(combined) }
            acceptedLearning = true
        }
        if configureSession(for: client), !session.buffer.isEmpty, refreshPrecedingText(for: client) {
            update(client)
        }
    }

}
