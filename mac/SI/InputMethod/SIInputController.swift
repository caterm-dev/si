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
    private var selection = CandidateSelection()
    private var markedTextState = MarkedTextState()
    private var chinesePunctuation = ChinesePunctuation()
    private var presentationRevision: UInt64 = 0
    private var candidatePlacementRevision: UInt64 = 0
    // TEMP-GEOMETRY-LOG
    #if DEBUG
    private let geometryControllerID = UUID()
    private var geometryClientID = UUID()
    private var geometryExperiment: CandidateGeometryLog.Experiment?
    #endif
    private var explicitlyNavigated = false
    private struct AIPrediction {
        let revision: UInt64
        let settingsGeneration: UInt64
        let languageGeneration: UInt64
        let application: String
        let pid: pid_t
        let candidate: InputCandidate
        let field: AICompletionField?
        let position: AICompletionField.Position?
        let window: AICompletionScreenshot.Window
        let selectionID: String?
        let suffix: String
    }
    private var aiRequestID: UUID?
    private var aiRowPhase: AICompletionActivity.Phase?
    private var aiTask: Task<Void, Never>?
    private var aiPrediction: AIPrediction?
    private weak var memoryClient: (any IMKTextInput)?
    private var applicationID: String?
    private var memoryGeneration: UInt64?
    private var memoryLanguageGeneration: UInt64?
    private var sessionContextGeneration: UInt64 = 0
    private var keyEventGeneration: UInt64 = 0
    private var modifierTap = ModifierTap()
    private weak var modifierTapClient: AnyObject?
    private var modifierTapSettingsGeneration: UInt64?

    // These are the same main-thread IMK UI callbacks as handle(_:client:).
    nonisolated override func recognizedEvents(_ sender: Any!) -> Int {
        Int(NSEvent.EventTypeMask([.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                  .otherMouseDown, .leftMouseDragged, .rightMouseDragged,
                                  .otherMouseDragged, .scrollWheel]).rawValue)
    }

    private lazy var candidatePanel: CandidatePanel = {
        let panel = CandidatePanel()
        panel.onLosePresentation = { [weak self] in
            guard let self else { return }
            self.presentationRevision &+= 1
            self.markedTextState.resetCandidateStart()
            self.session.setPrecedingText(nil)
            self.session.cancelCandidateGeneration()
            self.candidateWorker.cancel()
            self.invalidateAICompletion()
        }
        panel.onInterfaceLanguageChange = { [weak self] in
            guard let self, !self.candidatePanel.list.isUpdatingCandidates else { return }
            // Refresh presentation only; language changes must not read the host,
            // regenerate candidates, move selection or invalidate an AI request.
            self.candidatePanel.render(selection: self.selection,
                                       prediction: self.aiPrediction.map { $0.candidate.text + $0.suffix },
                                       predictionStatus: self.aiPrediction == nil ? self.aiRowPhase?.message : nil)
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
            self.commitCandidate(candidate, to: client)
        }
        panel.list.onSelectPrediction = { [weak self] in
            guard let self, let client = self.client() else { return }
            _ = self.acceptAICompletion(to: client)
        }
        panel.list.onToggleExpansion = { [weak self] in
            guard let self, self.candidatePanel.ownsPresentation,
                  let client = self.client() else { return }
            guard self.configureSession(for: client) else { return }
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
        guard let event, let client = sender as? any IMKTextInput else {
            modifierTap = ModifierTap()
            return false
        }
        let settings = LanguageSettings.shared
        if modifierTapClient !== client as AnyObject {
            modifierTap = ModifierTap()
            modifierTapClient = client as AnyObject
        }
        if modifierTapSettingsGeneration != settings.configurationGeneration || IsSecureEventInputEnabled() {
            modifierTap.cancel()
            modifierTapSettingsGeneration = settings.configurationGeneration
        }
        let isKeyboardEvent = [.keyDown, .keyUp, .flagsChanged].contains(event.type)
        let tapped = !IsSecureEventInputEnabled() && modifierTap.handle(type: event.type,
            keyCode: isKeyboardEvent ? event.keyCode : 0, modifiers: event.modifierFlags,
            timestamp: event.timestamp, shortcut: settings.directInputShortcut, mouseButtons: NSEvent.pressedMouseButtons)
        if event.type == .flagsChanged {
            if tapped { _ = toggleEnglishMode(for: client) }
            // Modifier presses and releases always remain available to the host.
            return false
        }
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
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

        let isLearningReturn = ReturnFieldLearning.matches(keyCode: event.keyCode, modifiers: event.modifierFlags,
                                                           isRepeat: event.isARepeat)
        if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty {
            commitLiteral(to: client)
            if isLearningReturn { recordReturnFieldLearning(from: client, keyGeneration: keyGeneration) }
            return false
        }

        if let action = AICompletionTabAction.resolve(keyCode: event.keyCode, modifiers: event.modifierFlags,
            isRepeat: event.isARepeat, enabled: AICompletionSettings.shared.enabled,
            composing: !session.buffer.isEmpty, hasSuggestion: aiPrediction != nil, pending: aiTask != nil) {
            if action == .wait { return true }
            guard resolveCandidateAction(for: client) else { return false }
            let revision = presentationRevision
            if action == .accept, acceptAICompletion(to: client) { return true }
            guard revision == presentationRevision else { return false }
            return requestAICompletion(to: client)
        }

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
        if session.buffer.isEmpty, !IsSecureEventInputEnabled(),
           let replacement = chinesePunctuation.replacement(for: text) {
            session.breakContext()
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
        let boundary = CompositionBoundary.resolve(text: text, selected: selected, explicitlySelected: explicitlyNavigated,
                                                   behavior: punctuation, punctuation: &chinesePunctuation)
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
        guard learning.canRecord, let app = applicationID, !ControlInputFocus.shared.usesDirectInput(in: app) else { return }
        let learningGeneration = learning.generation
        let languageGeneration = languages.configurationGeneration
        let revision = presentationRevision
        func isCurrent() -> Bool {
            let activeClient = self.client()
            return (activeClient as AnyObject?) === (client as AnyObject)
                && self.ownsReturnField(client, application: app) && self.presentationRevision == revision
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
            canContinue() && revision == presentationRevision && app != nil && !secure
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

    private func acceptCandidate(_ candidate: InputCandidate?, to client: any IMKTextInput) {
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
        let presentation = MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor, candidates: session.candidates)
        let boundary = secure ? nil : CandidateBoundaryReader.read(
            markedText: markedTextState.text ?? presentation.text,
            cursorUTF16Offset: markedTextState.caretUTF16Offset ?? presentation.cursorUTF16Offset,
            isCurrent: isCurrent, selection: { client.selectedRange() }, markedRange: { client.markedRange() },
            textWithActualRange: { range in
                var actual = NSRange(location: NSNotFound, length: 0)
                guard let text = client.string(from: range, actualRange: &actual) else { return nil }
                return (text, actual)
            },
            text: { client.attributedSubstring(from: $0)?.string })
        guard isCurrent() else { return }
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
        if secureInput { session.setPrecedingText(nil) }
        session.configure(languages: languages.enabledLanguages,
                          learning: memory.learning,
                          dictionary: UserDictionary(),
                          contextGeneration: sessionContextGeneration,
                          configurationGeneration: languages.configurationGeneration,
                          applicationMemory: memory,
                          compositionLearningEnabled: !secureInput,
                          punctuationCandidatesEnabled: false,
                          pinyinCorrectionMode: languages.pinyinCorrectionEnabled && !secureInput ? .conservative : .off,
                          rerankingEnabled: languages.localModelRankingEnabled && !secureInput,
                          useLargeModel: languages.useLargeModel)
        session.resumeCandidateGeneration()
        return true
    }

    private func stopConversionForDirectInput(in client: any IMKTextInput) {
        chinesePunctuation = ChinesePunctuation()
        candidateWorker.cancel()
        presentationRevision &+= 1
        invalidateAICompletion()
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
                    self.invalidateAICompletion()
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
        let settings = ApplicationMemorySettings.shared
        let languageGeneration = LanguageSettings.shared.configurationGeneration
        if let memoryGeneration, memoryGeneration != settings.generation
            || memoryLanguageGeneration != languageGeneration {
            sessionContextGeneration &+= 1
        }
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
        updateAISelection(to: client)
    }

    private func moveCandidateSelection(_ navigation: CandidateSelection.Navigation, to client: any IMKTextInput) {
        guard !session.buffer.isEmpty, configureSession(for: client) else { return }
        selection.navigate(navigation)
        explicitlyNavigated = true
        updateAISelection(to: client)
    }

    private func refreshCandidatePanel(to client: any IMKTextInput) {
        guard candidatePanel.ownsPresentation, markedTextState.text != nil else { return }
        // Retain the last published card while the new revision is pending.
        // Its rows are disabled until current choices replace them in place.
        guard session.pendingCandidateRequest == nil || session.hasCandidatePreview else {
            candidatePanel.holdForCandidateUpdate()
            // TEMP-GEOMETRY-LOG
            #if DEBUG
            deferGeometrySample(for: client)
            #endif
            return
        }
        let revision = presentationRevision
        candidatePlacementRevision &+= 1
        let placementRevision = candidatePlacementRevision
        guard !selection.candidates.isEmpty else {
            candidatePanel.orderOut(nil)
            // TEMP-GEOMETRY-LOG
            #if DEBUG
            deferGeometrySample(for: client)
            #endif
            return
        }
        if let anchor = markedTextState.candidateStart {
            candidatePanel.fit(selection: &selection, at: anchor,
                               prediction: aiPrediction.map { $0.candidate.text + $0.suffix },
                               predictionStatus: aiPrediction == nil ? aiRowPhase?.message : nil)
        } else {
            candidatePanel.render(selection: selection,
                                  prediction: aiPrediction.map { $0.candidate.text + $0.suffix },
                                  predictionStatus: aiPrediction == nil ? aiRowPhase?.message : nil)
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
        // TEMP-GEOMETRY-LOG
        #if DEBUG
        var samples: [(index: Int, rect: CGRect)] = []
        let sampleTime = Date()
        let sampleUptime = ProcessInfo.processInfo.systemUptime
        #endif
        // Like Squirrel, query the IMK line-height rectangle at inline zero for
        // every panel update. A valid document firstRect can still be misplaced.
        let screens = NSScreen.screens.map { CandidatePlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        guard let rect = CandidateGeometryReader.read(isCurrent: isCurrent, inlineRectangle: { index in
            var rect = NSRect.zero
            _ = client.attributes(forCharacterIndex: index, lineHeightRectangle: &rect)
            // TEMP-GEOMETRY-LOG
            #if DEBUG
            if !IsSecureEventInputEnabled() { samples.append((index, rect)) }
            #endif
            return rect
        }), isCurrent() else { return }
        markedTextState.updateCandidateStart(rect, screens: screens)
        let anchor = markedTextState.candidateStart
        if let anchor {
            let clientLevel = Int(client.windowLevel())
            guard isCurrent() else { return }
            candidatePanel.fit(selection: &selection, at: anchor,
                               prediction: aiPrediction.map { $0.candidate.text + $0.suffix },
                               predictionStatus: aiPrediction == nil ? aiRowPhase?.message : nil)
            candidatePanel.show(at: anchor, clientLevel: clientLevel)
        } else {
            candidatePanel.orderOut(nil)
        }
        // TEMP-GEOMETRY-LOG
        #if DEBUG
        if SettingsDefaults.shared.bool(forKey: CandidateGeometryLog.preferenceKey), !IsSecureEventInputEnabled() {
            let marked = client.markedRange()
            guard isCurrent() else { return }
            let selected = client.selectedRange()
            guard isCurrent(), !IsSecureEventInputEnabled() else { return }
            CandidateGeometryLog.shared.append(.init(
                time: sampleTime, bundleID: applicationID ?? "unknown",
                markedRange: marked, selectedRange: selected, samples: samples, selectedIndex: anchor == nil ? nil : 0,
                screen: anchor?.screen, windowFrame: candidatePanel.isVisible ? candidatePanel.frame : nil,
                timing: geometryExperiment.flatMap {
                    $0.revision == revision ? $0.timing(phase: .deferred, applied: true, sampledAt: sampleUptime) : nil
                }
            ))
        }
        #endif
    }

    // TEMP-GEOMETRY-LOG
    #if DEBUG
    private func deferGeometrySample(for client: any IMKTextInput) {
        guard let experiment = geometryExperiment, experiment.revision == presentationRevision else { return }
        DispatchQueue.main.async { [weak self, weak client] in
            guard let self, let client else { return }
            _ = self.sampleGeometry(for: client, experiment: experiment, phase: .deferred)
        }
    }

    /// Diagnostic samples never replace the candidate anchor or move the panel.
    @discardableResult
    private func sampleGeometry(for client: any IMKTextInput, experiment: CandidateGeometryLog.Experiment,
                                phase: CandidateGeometryLog.Phase) -> Bool {
        guard SettingsDefaults.shared.bool(forKey: CandidateGeometryLog.preferenceKey),
              !IsSecureEventInputEnabled() else { return true }
        func isCurrent() -> Bool {
            experiment.revision == presentationRevision && geometryExperiment?.id == experiment.id
                && candidatePanel.ownsPresentation && !session.buffer.isEmpty
                && (candidateClient as AnyObject?) === (client as AnyObject)
                && !ControlInputFocus.shared.usesDirectInput(in: applicationID)
                && !IsSecureEventInputEnabled()
        }
        guard isCurrent(), (self.client() as AnyObject?) === (client as AnyObject), isCurrent() else { return false }
        guard let snapshot = CandidateGeometryLog.sample(isEnabled: true, isCurrent: isCurrent, rectangle: {
            var rect = NSRect.zero
            _ = client.attributes(forCharacterIndex: 0, lineHeightRectangle: &rect)
            return rect
        }, markedRange: { client.markedRange() }, selectedRange: { client.selectedRange() }) else { return false }
        let screens = NSScreen.screens.map { CandidatePlacement.Screen(frame: $0.frame, visibleFrame: $0.visibleFrame) }
        let anchor = CandidateAnchor(snapshot.rect, screens: screens)
        CandidateGeometryLog.shared.append(.init(
            time: snapshot.time, bundleID: applicationID ?? "unknown", markedRange: snapshot.markedRange,
            selectedRange: snapshot.selectedRange, samples: [(0, snapshot.rect)], selectedIndex: nil,
            screen: anchor?.screen, windowFrame: candidatePanel.isVisible ? candidatePanel.frame : nil,
            timing: experiment.timing(phase: phase, applied: false, sampledAt: snapshot.uptime)
        ))
        return isCurrent()
    }
    #endif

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
            modifierTap = ModifierTap()
            modifierTapClient = nil
            if let client = client() { AppLearningContext.shared.update(client) }
            presentationRevision &+= 1
            invalidateAICompletion()
            candidateWorker.cancel()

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
            modifierTap = ModifierTap()
            modifierTapClient = nil
            AppLearningContext.shared.clear(client())
            ControlInputFocus.shared.unbind(client: client() as AnyObject?)
            presentationRevision &+= 1
            invalidateAICompletion()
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
             settingsTitle: L10n.text("SI Settings…"), updatesTitle: L10n.text("Check for Updates…"))
        }
        let menu = NSMenu(title: "SI")
        menu.autoenablesItems = false
        menu.addItem(withTitle: state.settingsTitle, action: #selector(showPreferences(_:)), keyEquivalent: "")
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
        invalidateAICompletion()
        let sameClient = candidateClient.map { ($0 as AnyObject) === (client as AnyObject) } ?? false
        // TEMP-GEOMETRY-LOG
        #if DEBUG
        geometryExperiment = nil
        if !sameClient { geometryClientID = UUID() }
        #endif
        if !sameClient {
            markedTextState.reset()
            candidatePanel.orderOut(nil)
        }
        candidateClient = client
        if session.pendingCandidateRequest != nil, !session.hasCandidatePreview {
            candidatePanel.holdForCandidateUpdate()
        }
        scheduleCandidateGeneration(for: client)

        selection.update(session.candidates)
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
            // TEMP-GEOMETRY-LOG
            #if DEBUG
            if !session.buffer.isEmpty, SettingsDefaults.shared.bool(forKey: CandidateGeometryLog.preferenceKey),
               !IsSecureEventInputEnabled() {
                let experiment = CandidateGeometryLog.Experiment(controllerID: geometryControllerID,
                                                                 clientID: geometryClientID, revision: revision)
                geometryExperiment = experiment
                guard sampleGeometry(for: client, experiment: experiment, phase: .beforeMarked) else { return }
            }
            #endif
            client.setMarkedText(text, selectionRange: markedSelection,
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
            // TEMP-GEOMETRY-LOG
            #if DEBUG
            if let experiment = geometryExperiment, experiment.revision == revision {
                guard sampleGeometry(for: client, experiment: experiment, phase: .afterMarked) else { return }
            }
            #endif
        }
        // A nested key, commit or focus callback supersedes this host update.
        guard revision == presentationRevision, candidatePanel.ownsPresentation else { return }
        guard revision == presentationRevision else { return }
        selection.update(session.candidates)
        if session.buffer.isEmpty {
            markedTextState.reset()
            candidatePanel.orderOut(nil)
        } else {
            refreshCandidatePanel(to: client)
            guard revision == presentationRevision, candidatePanel.ownsPresentation else { return }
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

    private func updateAISelection(to client: any IMKTextInput) {
        presentationRevision &+= 1
        invalidateAICompletion()
        refreshCandidatePanel(to: client)
    }

    private func invalidateAICompletion() {
        aiTask?.cancel()
        aiTask = nil
        aiPrediction = nil
        aiRowPhase = nil
        if let aiRequestID { AICompletionActivity.shared.update(.cancelled, requestID: aiRequestID) }
        aiRequestID = nil
    }

    private func showAIPhase(_ phase: AICompletionActivity.Phase, requestID: UUID, to client: any IMKTextInput) {
        guard aiRequestID == requestID else { return }
        AICompletionActivity.shared.update(phase, requestID: requestID)
        aiRowPhase = phase
        refreshCandidatePanel(to: client)
    }

    private func aiContextIsCurrent(revision: UInt64, settingsGeneration: UInt64, languageGeneration: UInt64,
                                    app: String, pid: pid_t, client: any IMKTextInput) -> Bool {
        let settings = AICompletionSettings.shared
        let languages = LanguageSettings.shared
        let activeClient = self.client()
        return candidatePanel.ownsPresentation && candidatePanel.isVisible && revision == presentationRevision
            && (candidateClient as AnyObject?) === (client as AnyObject)
            && (activeClient as AnyObject?) === (client as AnyObject)
            && applicationID == app && NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
            && settings.generation == settingsGeneration && settings.enabled
            && languages.configurationGeneration == languageGeneration
            && !ControlInputFocus.shared.usesDirectInput(in: app) && !IsSecureEventInputEnabled()
    }

    private func aiField(from client: any IMKTextInput, isCurrent: @MainActor () -> Bool) -> AICompletionField? {
        let marked = MarkedTextPresentation(buffer: session.buffer, cursor: session.cursor, candidates: session.candidates)
        return AICompletionField.read(markedText: markedTextState.text ?? marked.text,
                                      cursorUTF16Offset: markedTextState.caretUTF16Offset ?? marked.cursorUTF16Offset,
                                      isCurrent: isCurrent, selection: { client.selectedRange() },
                                      markedRange: { client.markedRange() }, length: { client.length() },
                                      text: { client.attributedSubstring(from: $0)?.string })
    }

    private func aiPosition(from client: any IMKTextInput,
                            isCurrent: @MainActor () -> Bool) -> AICompletionField.Position? {
        guard isCurrent() else { return nil }
        let marked = client.markedRange()
        guard isCurrent() else { return nil }
        let selection = client.selectedRange()
        guard isCurrent() else { return nil }
        return .init(marked: marked, selection: selection)
    }

    /// Plain Tab owns this request. Ordinary edits and candidate delivery never start AI work.
    private func requestAICompletion(to client: any IMKTextInput) -> Bool {
        let settings = AICompletionSettings.shared
        guard settings.enabled, !session.buffer.isEmpty, !IsSecureEventInputEnabled(),
              let app = applicationID, let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier == app, !ControlInputFocus.shared.usesDirectInput(in: app) else { return false }
        guard configureSession(for: client), !session.buffer.isEmpty else { return false }
        let activity = AICompletionActivity.shared
        let requestID = activity.begin(.readingContext)
        aiRequestID = requestID
        guard CGPreflightScreenCaptureAccess() else {
            settings.reportScreenshotFailure(.permissionRequired)
            showAIPhase(.failed, requestID: requestID, to: client)
            return true
        }
        guard session.cursor == session.buffer.count else {
            showAIPhase(.moveCaretToEnd, requestID: requestID, to: client)
            return true
        }
        guard session.buffer.utf8.count <= 512,
              let candidate = (currentCandidate.flatMap { !$0.isPartial && !$0.requiresExplicitSelection ? $0 : nil })
                ?? session.candidates.first(where: { !$0.isPartial && !$0.requiresExplicitSelection }), !candidate.isPunctuation,
              candidate.text.utf8.count <= 512 else {
            showAIPhase(.selectWholeCandidate, requestID: requestID, to: client)
            return true
        }
        settings.reportFailure(nil)
        let input = session.buffer
        let pid = front.processIdentifier
        let revision = presentationRevision
        let windowLevel = Int(client.windowLevel())
        guard revision == presentationRevision, aiRequestID == requestID else { return true }
        guard let window = AICompletionScreenshot.frontWindow(pid: pid, level: windowLevel) else {
            settings.reportScreenshotFailure(.windowNotFound(windowLevel))
            showAIPhase(.failed, requestID: requestID, to: client)
            return true
        }
        let settingsGeneration = settings.generation
        let languageGeneration = LanguageSettings.shared.configurationGeneration
        let provider = settings.provider
        let cliPath = settings.cliPath
        let selectionID = currentCandidate?.id
        showAIPhase(.readingContext, requestID: requestID, to: client)
        guard revision == presentationRevision, aiRequestID == requestID else { return true }
        aiTask = Task { [weak self, weak client] in
            guard let self, let client else { return }
            defer {
                if self.aiRequestID == requestID { self.aiTask = nil }
                activity.finishIfPending(requestID: requestID)
            }
            @MainActor func isCurrent() -> Bool {
                !Task.isCancelled && self.aiContextIsCurrent(revision: revision, settingsGeneration: settingsGeneration,
                    languageGeneration: languageGeneration, app: app, pid: pid, client: client)
                    && AICompletionScreenshot.frontWindow(pid: pid, level: window.level) == window
            }
            do {
                guard isCurrent() else { return }
                let field = self.aiField(from: client, isCurrent: isCurrent)
                let position = self.aiPosition(from: client, isCurrent: isCurrent)
                guard isCurrent() else { return }
                let screenshot = try await AICompletionScreenshot.capture(window: window)
                guard isCurrent() else { return }
                let key = provider == .openAI ? await AICompletionCredentials.shared.read() : nil
                guard isCurrent(), self.aiField(from: client, isCurrent: isCurrent) == field, isCurrent(),
                      self.aiPosition(from: client, isCurrent: isCurrent) == position, isCurrent() else { return }
                let context = AICompletionContext(currentInput: input, candidate: candidate.text,
                                                  fieldBefore: field?.before, fieldAfter: field?.after)
                self.showAIPhase(.predicting, requestID: requestID, to: client)
                guard isCurrent() else { return }
                let suffix = try await provider.predict(context, cliPath: cliPath, apiKey: key, screenshot: screenshot.png)
                guard isCurrent() else { return }
                guard self.aiField(from: client, isCurrent: isCurrent) == field, isCurrent(),
                      self.aiPosition(from: client, isCurrent: isCurrent) == position, isCurrent() else {
                    if isCurrent() { self.showAIPhase(.contextChanged, requestID: requestID, to: client) }
                    return
                }
                settings.reportFailure(nil)
                guard let suffix else {
                    self.showAIPhase(.noSuggestion, requestID: requestID, to: client)
                    return
                }
                self.aiPrediction = AIPrediction(revision: revision, settingsGeneration: settingsGeneration,
                    languageGeneration: languageGeneration, application: app, pid: pid, candidate: candidate,
                    field: field, position: position, window: window, selectionID: selectionID, suffix: suffix)
                self.showAIPhase(.ready, requestID: requestID, to: client)
            } catch {
                guard isCurrent() else { return }
                if let failure = error as? AICompletionScreenshot.Failure {
                    settings.reportScreenshotFailure(failure)
                } else {
                    settings.reportFailure((error as? AICompletionProvider.Failure)?.message ?? AICompletionProvider.Failure.request.message)
                }
                self.showAIPhase(.failed, requestID: requestID, to: client)
            }
        }
        return true
    }

    private func acceptAICompletion(to client: any IMKTextInput) -> Bool {
        guard let prediction = aiPrediction, configureSession(for: client) else { return false }
        func isCurrent() -> Bool {
            aiContextIsCurrent(revision: prediction.revision, settingsGeneration: prediction.settingsGeneration,
                               languageGeneration: prediction.languageGeneration, app: prediction.application,
                               pid: prediction.pid, client: client)
        }
        guard CGPreflightScreenCaptureAccess(),
              currentCandidate?.id == prediction.selectionID,
              session.candidates.contains(where: { $0 == prediction.candidate }),
              isCurrent(), aiField(from: client, isCurrent: isCurrent) == prediction.field, isCurrent(),
              aiPosition(from: client, isCurrent: isCurrent) == prediction.position, isCurrent(),
              AICompletionScreenshot.frontWindow(pid: prediction.pid, level: prediction.window.level) == prediction.window, isCurrent() else {
            // Never cancel work or refresh a panel created by a reentrant key.
            if aiPrediction?.revision == prediction.revision, presentationRevision == prediction.revision,
               candidatePanel.ownsPresentation, (candidateClient as AnyObject?) === (client as AnyObject) {
                invalidateAICompletion()
                refreshCandidatePanel(to: client)
            }
            return false
        }
        let commit = session.commitResult(prediction.candidate, reason: .aiCompletion)
        apply(commit, suffix: prediction.suffix, to: client)
        return true
    }

    private func commitLiteral(to client: any IMKTextInput) {
        defer { session.breakContext() }
        guard !session.buffer.isEmpty else { return }
        apply(session.commitResult(reason: .literal), to: client)
    }

    @discardableResult
    private func insert(_ text: String, into client: any IMKTextInput, continuingComposition: Bool = false) -> Bool {
        presentationRevision &+= 1
        let revision = presentationRevision
        invalidateAICompletion()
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

    private func apply(_ commit: InputCommit, prefix: String = "", suffix: String = "", to client: any IMKTextInput) {
        let app = applicationID
        let memory = ApplicationMemorySettings.shared
        let generation = memory.generation
        let contextGeneration = sessionContextGeneration
        let languageGeneration = LanguageSettings.shared.configurationGeneration
        let recordsVocabulary = memory.usesVocabulary && !IsSecureEventInputEnabled()
        var acceptedLearning = false
        defer { if !acceptedLearning { session.discardCompositionLearning() } }
        let history = InputHistorySettings.shared
        let historyGeneration = history.generation
        let recordsHistory = history.canRecord
        guard insert(prefix + commit.text + suffix, into: client,
                     continuingComposition: !commit.remainingInput.isEmpty) else { return }
        guard app == applicationID else { return }
        guard !ControlInputFocus.shared.usesDirectInput(in: app) else {
            configureSession(for: client)
            return
        }
        if recordsHistory { history.record(commit, prefix: prefix, suffix: suffix, expectedGeneration: historyGeneration) }
        if recordsVocabulary,
           (memoryClient as AnyObject?) === (client as AnyObject),
           (self.client() as AnyObject?) === (client as AnyObject), contextGeneration == sessionContextGeneration,
           languageGeneration == LanguageSettings.shared.configurationGeneration, !IsSecureEventInputEnabled(),
           generation == memory.generation, memory.usesVocabulary {
            let combined = session.recordSuccessfulCommit(commit)
            memory.recordVocabulary(commit)
            if let combined { memory.recordVocabulary(combined) }
            acceptedLearning = true
        }
        if configureSession(for: client), !session.buffer.isEmpty, refreshPrecedingText(for: client) {
            update(client)
        }
    }

}
