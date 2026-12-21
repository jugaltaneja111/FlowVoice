import UIKit
import Network
import FlowVoiceCore

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    private let store = AppGroupStore()
    private let settingsStore = SettingsStore.appGroupStore()
    private let secrets = SharedSecretStore.makeDefault()
    private var snapshot = DictationSessionSnapshot()
    private var settings = FlowVoiceSettings.default
    private var pollTimer: Timer?
    private var lastInsertedSession: UUID?
    private var lastURLOpenSucceeded: Bool?
    private var usingDirectCapture = false
    private var didInsertFinalResult = false
    private var fallbackNote: String?
    private let pathMonitor = NWPathMonitor()
    private var isOnline = true

    private var stateObserver: DarwinNotificationObserver?
    private var resultObserver: DarwinNotificationObserver?
    private var heartbeatObserver: DarwinNotificationObserver?

    private let idleView = KeyboardIdleView()
    private let listeningView = KeyboardListeningView()
    private var heightConstraint: NSLayoutConstraint?
    private let urlOpener = KeyboardURLOpener()
    private let directDictation = KeyboardDirectDictation()

    override func viewDidLoad() {
        super.viewDidLoad()
        store.markKeyboardSeen()
        store.saveKeyboardFullAccess(hasFullAccess)
        settings = settingsStore.load()
        snapshot = store.loadSnapshot()
        lastInsertedSession = store.loadLastInsertedSession()
        pathMonitor.pathUpdateHandler = { [weak self] path in
            DispatchQueue.main.async {
                self?.isOnline = path.status == .satisfied
            }
        }
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (controller: KeyboardViewController, _) in
            controller.refreshAppearance()
        }
        pathMonitor.start(queue: DispatchQueue(label: "flowvoice.keyboard.network"))
        configureChrome()
        observeIPC()
        urlOpener.install(on: self, url: AppGroupConstants.dictateURL)
        directDictation.attach(to: view)
        directDictation.onLevel = { [weak self] level in
            guard let self, self.usingDirectCapture else { return }
            self.snapshot.audioLevel = min(1, max(0, level * 8))
            self.listeningView.apply(snapshot: self.snapshot)
        }
        directDictation.onPartial = { [weak self] text in
            guard let self, self.usingDirectCapture else { return }
            self.snapshot.partialText = text
            self.listeningView.apply(snapshot: self.snapshot)
        }
        refreshAppearance()
        refreshUI()
        startPolling()
        recoverStuckLaunchIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        store.saveKeyboardFullAccess(hasFullAccess)
        settings = settingsStore.load()
        snapshot = store.loadSnapshot()
        refreshAppearance()
        refreshUI()
        recoverStuckLaunchIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        refreshAppearance()
        idleView.refreshFromDocument()
        refreshUI()
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        idleView.refreshFromDocument()
        refreshAppearance()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        refreshAppearance()
    }

    deinit {
        pollTimer?.invalidate()
        pathMonitor.cancel()
    }

    private func configureChrome() {
        idleView.translatesAutoresizingMaskIntoConstraints = false
        listeningView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(idleView)
        view.addSubview(listeningView)

        let height = view.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyboardHeight)
        height.priority = .defaultHigh
        heightConstraint = height

        NSLayoutConstraint.activate([
            idleView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            idleView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            idleView.topAnchor.constraint(equalTo: view.topAnchor),
            idleView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            listeningView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listeningView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            listeningView.topAnchor.constraint(equalTo: view.topAnchor),
            listeningView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            height
        ])

        idleView.documentContext = { [weak self] in
            self?.textDocumentProxy.documentContextBeforeInput
        }
        idleView.drawerStatus = { [weak self] in
            self?.drawerSummary() ?? KeyboardDrawerStatus(summary: "On-device Apple Speech", status: "Keyboard ready")
        }
        idleView.onInsert = { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
        idleView.onDelete = { [weak self] in
            self?.textDocumentProxy.deleteBackward()
        }
        idleView.onDeleteWord = { [weak self] in
            self?.deleteCurrentWord()
        }
        idleView.onReturn = { [weak self] in
            self?.textDocumentProxy.insertText("\n")
        }
        idleView.selectedText = { [weak self] in self?.textDocumentProxy.selectedText }
        idleView.replaceSelection = { [weak self] original, replacement in
            guard let self, self.textDocumentProxy.selectedText == original else { return }
            self.textDocumentProxy.insertText(replacement)
        }
        idleView.onDictate = { [weak self] in
            self?.beginDictation()
        }
        idleView.onReplaceCurrentWord = { [weak self] suggestion in
            self?.replaceCurrentWord(with: suggestion)
        }
        idleView.onSettingsChanged = { [weak self] settings in
            guard let self else { return }
            var fresh = self.settingsStore.load()
            fresh.writingMode = settings.writingMode
            fresh.defaultTone = settings.defaultTone
            fresh.speechEngine = settings.speechEngine
            self.settings = fresh
            self.settingsStore.save(fresh)
        }
        idleView.onMenuChanged = { [weak self] in
            self?.refreshUI()
        }
        idleView.onOpenSettings = { [weak self] in
            self?.openSettings()
        }
        idleView.apply(settings: settings)

        listeningView.onCancel = { [weak self] in
            self?.cancelDictation()
        }
        listeningView.onFinish = { [weak self] in
            guard let self else { return }
            if self.snapshot.phase == .failed || self.snapshot.phase == .launching {
                self.beginDictation()
            } else if self.snapshot.phase == .recording {
                self.finishDictation()
            }
        }
        listeningView.onOpenApp = { [weak self] in
            self?.openContainerApp()
        }
        listeningView.onRetry = { [weak self] in
            self?.beginDictation()
        }
    }

    private func refreshAppearance() {
        let theme = KeyboardTheme.resolve(
            appearance: textDocumentProxy.keyboardAppearance ?? .default,
            trait: traitCollection
        )
        view.backgroundColor = theme.background
        idleView.apply(theme: theme)
        listeningView.apply(theme: theme)
        idleView.apply(settings: settings)
    }

    private func drawerSummary() -> KeyboardDrawerStatus {
        let apiKey = (try? secrets.get(account: KeychainAccount.elevenLabsAPIKey)) ?? ""
        let resolution = SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: apiKey,
            isOnline: isOnline,
            forKeyboard: true
        )
        AppGroupConstants.sharedDefaults.set(apiKey.isEmpty ? "Unavailable" : "Accessible", forKey: "keyboard.lastKeyCheck")
        if apiKey.isEmpty, AppGroupConstants.sharedDefaults.bool(forKey: "scribe.appHasKey"),
           settings.speechEngine == .elevenLabs, !settings.privacyMode, settings.hybridMode != .onDeviceOnly, isOnline {
            return KeyboardDrawerStatus(summary: "ElevenLabs via FlowVoice", status: "The app will process your recording.")
        }
        var statusParts: [String] = []
        statusParts.append(hasFullAccess ? "Full Access ready" : "Full Access needed")
        statusParts.append(AppGroupConstants.isAppGroupAvailable ? "App Group ready" : "App Group unavailable")
        if let fallbackNote, !fallbackNote.isEmpty {
            statusParts.append(fallbackNote)
        } else if let note = resolution.fallbackNote {
            statusParts.append(note)
        }
        return KeyboardDrawerStatus(
            summary: resolution.summaryLabel,
            status: statusParts.joined(separator: " · ")
        )
    }

    private func observeIPC() {
        stateObserver = DarwinNotificationObserver(name: DarwinNotificationName.state) { [weak self] in
            DispatchQueue.main.async { self?.reloadSnapshot() }
        }
        resultObserver = DarwinNotificationObserver(name: DarwinNotificationName.result) { [weak self] in
            DispatchQueue.main.async { self?.insertCompletedTextIfNeeded() }
        }
        heartbeatObserver = DarwinNotificationObserver(name: DarwinNotificationName.heartbeat) { [weak self] in
            DispatchQueue.main.async { self?.reloadSnapshot() }
        }
    }

    private func startPolling() {
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in
            self?.reloadSnapshot()
        }
    }

    private func recoverStuckLaunchIfNeeded() {
        snapshot = store.loadSnapshot()
        if DictationFlow.shouldTimeoutLaunch(snapshot: snapshot) {
            failLaunch()
        }
    }

    private func reloadSnapshot() {
        if usingDirectCapture { return }
        snapshot = store.loadSnapshot()
        let meter = store.loadMeter()
        snapshot.audioLevel = meter.level
        if !meter.routeName.isEmpty {
            snapshot.inputRouteName = meter.routeName
        }
        if DictationFlow.shouldTimeoutLaunch(snapshot: snapshot) {
            failLaunch()
            return
        }
        if snapshot.phase == .launching, snapshot.isContainerReady {
            refreshUI()
            return
        }
        if snapshot.phase == .ready, snapshot.isContainerReady {
            send(.start)
            return
        }
        refreshUI()
        if snapshot.phase == .completed {
            insertCompletedTextIfNeeded()
        }
    }

    private func refreshUI() {
        let listening = snapshot.phase == .recording
            || snapshot.phase == .processing
            || snapshot.phase == .launching
            || snapshot.phase == .ready
            || snapshot.phase == .failed
        idleView.isHidden = listening
        listeningView.isHidden = !listening
        idleView.apply(settings: settings)
        listeningView.apply(snapshot: snapshot)
        heightConstraint?.constant = snapshot.phase == .failed ? 392 : KeyboardMetrics.keyboardHeight
    }

    private func beginDictation() {
        snapshot = store.loadSnapshot()
        lastURLOpenSucceeded = nil
        fallbackNote = nil

        if snapshot.phase == .recording, usingDirectCapture {
            finishDictation()
            return
        }

        didInsertFinalResult = false

        if !hasFullAccess {
            failImmediately(KeyboardLaunchDiagnostics(hasFullAccess: false, appGroupAvailable: AppGroupConstants.isAppGroupAvailable).timeoutMessage)
            return
        }

        // A new recording supersedes a retry pointer. Its file remains recoverable.
        if store.loadPendingKeyboardAudio() != nil { store.clearPendingKeyboardAudio() }
        if snapshot.isContainerReady {
            usingDirectCapture = false
            let result = DictationFlow.keyboardMicTapped(
                snapshot: snapshot,
                languageCode: settings.languageCode,
                tone: settings.defaultTone,
                context: settings.defaultContext,
                quietMode: settings.quietModeDefault
            )
            if let command = result.command {
                store.saveCommand(command)
            }
            store.saveSnapshot(result.snapshot)
            DarwinNotifier.post(DarwinNotificationName.command)
            snapshot = result.snapshot
            refreshUI()
            return
        }

        startDirectDictation()
    }

    private func startDirectDictation() {
        settings = settingsStore.load()
        usingDirectCapture = true
        didInsertFinalResult = false
        snapshot.sessionID = UUID()
        snapshot.phase = .recording
        snapshot.partialText = "Listening"
        snapshot.finalText = ""
        snapshot.inputRouteName = "iPhone Microphone"
        snapshot.errorMessage = nil
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
        let apiKey = (try? secrets.get(account: KeychainAccount.elevenLabsAPIKey)) ?? ""
        let resolution = SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: apiKey,
            isOnline: isOnline,
            forKeyboard: true
        )
        fallbackNote = resolution.fallbackNote
        let personalization = store.loadPersonalization()
        let hints = DictionaryCorrector().hints(from: personalization.dictionary)
        directDictation.start(
            settings: settings,
            apiKey: apiKey,
            useRealtime: resolution.useElevenLabs && settings.elevenLabs.keyboardMode == .realtime,
            keyterms: hints
        )
    }

    private func finishDictation() {
        if usingDirectCapture {
            Task { await finishDirectDictation() }
            return
        }
        snapshot = store.loadSnapshot()
        let transition = DictationFlow.finish(snapshot: snapshot)
        store.saveCommand(transition.1)
        store.saveSnapshot(transition.0)
        DarwinNotifier.post(DarwinNotificationName.command)
        snapshot = transition.0
        refreshUI()
    }

    private func finishDirectDictation() async {
        snapshot.phase = .processing
        snapshot.partialText = snapshot.partialText == "Listening" ? "Cleaning up..." : snapshot.partialText
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
        do {
            let captured = try await directDictation.finish()
            settings = settingsStore.load()
            let personalization = store.loadPersonalization()
            let hints = DictionaryCorrector().hints(from: personalization.dictionary)
            do {
                let (raw, provider) = try await transcribeCapturedAudio(captured, hints: hints)
                guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FlowVoiceAIError.emptyTranscript }
                let cleaned = await cleanKeyboardTranscript(raw, personalization: personalization)
                guard WritingPlan.isFormatting(cleaned) || !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw FlowVoiceAIError.emptyTranscript
                }
                AppGroupConstants.sharedDefaults.set(provider, forKey: KeyboardSpeechOutcome.lastProviderKey)
                let sessionID = snapshot.sessionID
                insertDirectResult(cleaned)
                if lastInsertedSession == sessionID, KeyboardHistoryInbox.enabled, !WritingPlan.isFormatting(cleaned) {
                    let row = DictationRecordDTO(id: sessionID, rawText: raw, cleanedText: cleaned,
                        languageCode: settings.languageCode, tone: settings.defaultTone,
                        engine: provider.hasPrefix("ElevenLabs") ? .cloud : .onDevice,
                        durationSeconds: captured.duration, wordCount: cleaned.split { $0.isWhitespace }.count)
                    do {
                        guard let root = AppGroupConstants.containerURL else { throw CocoaError(.fileNoSuchFile) }
                        try KeyboardHistoryInbox(root: root).enqueue(row)
                    } catch {
                        AppGroupConstants.sharedDefaults.set(true, forKey: KeyboardHistoryInbox.failureKey)
                    }
                }
                try? FileManager.default.removeItem(at: captured.url)
                usingDirectCapture = false
            } catch {
                usingDirectCapture = false
                if KeyboardSpeechOutcome.isEmpty(error) {
                    try? FileManager.default.removeItem(at: captured.url)
                    return endSilentCapture()
                }
                store.savePendingKeyboardAudio(fileName: captured.url.lastPathComponent)
                if case AppTranscription.required = error {
                    failImmediately("The key is available in FlowVoice. Tap Open FlowVoice to transcribe this recording.")
                } else {
                    failImmediately("Couldn’t transcribe. Open FlowVoice to retry this recording.")
                }
            }
        } catch {
            usingDirectCapture = false
            if KeyboardSpeechOutcome.isEmpty(error) { return endSilentCapture() }
            failImmediately("Recording unavailable. Tap Retry or open FlowVoice.")
        }
    }

    private enum AppTranscription: Error { case required }

    private func endSilentCapture() {
        directDictation.cancel()
        usingDirectCapture = false
        snapshot.phase = .idle
        snapshot.partialText = ""
        snapshot.finalText = ""
        snapshot.errorMessage = nil
        snapshot.audioLevel = 0
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
    }

    private func transcribeCapturedAudio(
        _ captured: (url: URL, duration: TimeInterval, pcm: Data, realtimeText: String?),
        hints: [String]
    ) async throws -> (String, String) {
        if let realtime = captured.realtimeText?.trimmingCharacters(in: .whitespacesAndNewlines), !realtime.isEmpty {
            return (realtime, "ElevenLabs · Realtime")
        }
        let apiKey = (try? secrets.get(account: KeychainAccount.elevenLabsAPIKey)) ?? ""
        let resolution = SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: apiKey,
            isOnline: isOnline,
            forKeyboard: true
        )
        if apiKey.isEmpty, settings.speechEngine == .elevenLabs,
           !settings.privacyMode, settings.hybridMode != .onDeviceOnly, isOnline,
           AppGroupConstants.sharedDefaults.bool(forKey: "scribe.appHasKey"),
           AppGroupConstants.isAppGroupAvailable {
            // The app can transcribe this recording without exposing its private key.
            throw AppTranscription.required
        }
        if resolution.useElevenLabs {
            do {
                let result = try await ElevenLabsClient().transcribeBatch(
                    settings: settings.elevenLabs,
                    apiKey: apiKey,
                    fileURL: captured.url,
                    mimeType: "audio/wav",
                    languageCode: settings.languageCode,
                    diarize: false,
                    keyterms: hints
                )
                return (result.text, "ElevenLabs · Batch")
            } catch {
                if KeyboardSpeechOutcome.isEmpty(error) { throw error }
                fallbackNote = "ElevenLabs was unavailable, so FlowVoice used on-device Apple Speech."
            }
        }
        let localText = try await KeyboardSpeechTranscriber.transcribe(
            fileURL: captured.url,
            languageCode: settings.languageCode,
            hints: hints
        )
        return (localText, "Apple Speech · On device")
    }

    private func cleanKeyboardTranscript(
        _ raw: String,
        personalization: (dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO])
    ) async -> String {
        let plan = WritingPlan(raw, mode: settings.writingMode, commands: settings.voiceCommands,
                               tone: settings.defaultTone, context: settings.defaultContext)
        if let literal = plan.commandResult { return literal }
        if plan.mode == .verbatim { return plan.text }
        let request = plan.request(dictionary: personalization.dictionary, snippets: personalization.snippets,
                                   language: settings.languageCode)
        if AppleFoundationCleanup.isAvailable, plan.mode != .hinglish,
           let result = try? await AppleFoundationCleanupProvider().cleanup(request) {
            return plan.finish(result.text)
        }
        return plan.finish(LocalCleanupEngine().cleanup(request).text)
    }

    private func insertDirectResult(_ text: String) {
        let trimmed = WritingPlan.isFormatting(text) ? text : text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            failImmediately("No speech was recognized. Tap Retry and speak again.")
            return
        }
        snapshot.phase = .completed
        snapshot.finalText = trimmed
        snapshot.partialText = trimmed
        store.saveSnapshot(snapshot)
        insertCompletedTextIfNeeded()
    }

    private func cancelDictation() {
        if usingDirectCapture {
            directDictation.cancel()
            usingDirectCapture = false
        }
        snapshot = store.loadSnapshot()
        if snapshot.phase == .launching || snapshot.phase == .failed || snapshot.phase == .recording {
            var idle = snapshot
            idle.phase = .idle
            idle.partialText = ""
            idle.errorMessage = nil
            store.saveSnapshot(idle)
            snapshot = idle
            refreshUI()
            if snapshot.phase == .idle {
                let transition = DictationFlow.cancel(snapshot: snapshot)
                store.saveCommand(transition.1)
                DarwinNotifier.post(DarwinNotificationName.command)
            }
            return
        }
        let transition = DictationFlow.cancel(snapshot: snapshot)
        store.saveCommand(transition.1)
        store.saveSnapshot(transition.0)
        DarwinNotifier.post(DarwinNotificationName.command)
        var idle = transition.0
        idle.phase = .idle
        store.saveSnapshot(idle)
        snapshot = idle
        refreshUI()
    }

    private func send(_ kind: DictationCommandKind) {
        let command = DictationCommand(
            kind: kind,
            languageCode: settings.languageCode,
            tone: settings.defaultTone,
            context: settings.defaultContext,
            quietMode: settings.quietModeDefault
        )
        store.saveCommand(command)
        DarwinNotifier.post(DarwinNotificationName.command)
        if kind == .start {
            var next = store.loadSnapshot()
            next.phase = .recording
            next.partialText = "Listening"
            store.saveSnapshot(next)
        }
        reloadSnapshot()
    }

    private func insertCompletedTextIfNeeded() {
        snapshot = store.loadSnapshot()
        let persisted = lastInsertedSession ?? store.loadLastInsertedSession()
        let decision = KeyboardTranscriptInsertion.decide(
            snapshot: snapshot,
            lastInsertedSession: persisted,
            documentContextBeforeInput: textDocumentProxy.documentContextBeforeInput
        )
        guard decision.shouldInsert, !didInsertFinalResult else { return }
        didInsertFinalResult = true
        lastInsertedSession = decision.sessionID
        store.saveLastInsertedSession(decision.sessionID)
        textDocumentProxy.insertText(decision.text)
        store.saveLastInsertedText(KeyboardHistoryInbox.enabled ? snapshot.finalText.trimmingCharacters(in: .whitespacesAndNewlines) : "")
        var next = snapshot
        next.phase = .idle
        next.partialText = ""
        next.finalText = ""
        next.audioLevel = 0
        store.saveSnapshot(next)
        snapshot = next
        refreshUI()
        idleView.refreshFromDocument()
    }

    private func replaceCurrentWord(with suggestion: String) {
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let word = KeyboardTypingHelpers.currentWord(before: before)
        for _ in 0..<word.count {
            textDocumentProxy.deleteBackward()
        }
        textDocumentProxy.insertText(suggestion)
    }

    private func deleteCurrentWord() {
        let before = textDocumentProxy.documentContextBeforeInput
        let count = KeyboardTypingHelpers.wordDeleteCount(before: before)
        for _ in 0..<count {
            textDocumentProxy.deleteBackward()
        }
    }

    private func failLaunch() {
        let diagnostics = KeyboardLaunchDiagnostics(
            hasFullAccess: hasFullAccess,
            appGroupAvailable: AppGroupConstants.isAppGroupAvailable,
            urlOpenAttempted: true,
            urlOpenSucceeded: lastURLOpenSucceeded
        )
        snapshot = DictationFlow.launchTimedOut(snapshot: store.loadSnapshot(), diagnostics: diagnostics)
        store.saveSnapshot(snapshot)
        refreshUI()
    }

    private func failImmediately(_ message: String) {
        var failed = store.loadSnapshot()
        failed.phase = .failed
        failed.errorMessage = message
        failed.updatedAt = Date()
        store.saveSnapshot(failed)
        snapshot = failed
        refreshUI()
    }

    private func openSettings() {
        urlOpener.open(AppGroupConstants.settingsURL, extensionContext: extensionContext) { _ in }
        _ = KeyboardURLOpener.openViaResponderChain(AppGroupConstants.settingsURL, from: self)
    }

    private func openContainerApp() {
        let url = AppGroupConstants.dictateURL
        urlOpener.open(url, extensionContext: extensionContext) { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastURLOpenSucceeded = success || KeyboardURLOpener.openViaResponderChain(url, from: self)
                if self.lastURLOpenSucceeded == false {
                    self.failLaunch()
                }
            }
        }
        if !KeyboardURLOpener.openViaResponderChain(url, from: self) {
            // The SwiftUI opener is asynchronous; timeout handles a silent failure.
        }
    }
}
