import UIKit
import FlowVoiceCore

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController {
    private let store = AppGroupStore()
    private let settingsStore = SettingsStore.appGroupStore()
    private var snapshot = DictationSessionSnapshot()
    private var settings = FlowVoiceSettings.default
    private var pollTimer: Timer?
    private var lastInsertedSession: UUID?
    private var lastURLOpenSucceeded: Bool?
    private var usingDirectCapture = false
    private var didInsertFinalResult = false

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
        configureChrome()
        observeIPC()
        urlOpener.install(on: self, url: AppGroupConstants.dictateURL)
        directDictation.attach(to: view)
        directDictation.onLevel = { [weak self] level in
            guard let self, self.usingDirectCapture else { return }
            self.snapshot.audioLevel = min(1, max(0, level * 8))
            self.listeningView.apply(snapshot: self.snapshot)
        }
        refreshUI()
        startPolling()
        recoverStuckLaunchIfNeeded()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        store.saveKeyboardFullAccess(hasFullAccess)
        settings = settingsStore.load()
        snapshot = store.loadSnapshot()
        idleView.needsGlobe = needsInputModeSwitchKey
        listeningView.needsGlobe = needsInputModeSwitchKey
        refreshUI()
        recoverStuckLaunchIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        idleView.needsGlobe = needsInputModeSwitchKey
        listeningView.needsGlobe = needsInputModeSwitchKey
        refreshUI()
    }

    deinit {
        pollTimer?.invalidate()
    }

    private func configureChrome() {
        view.backgroundColor = KeyboardPalette.background
        idleView.translatesAutoresizingMaskIntoConstraints = false
        listeningView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(idleView)
        view.addSubview(listeningView)

        let height = view.heightAnchor.constraint(equalToConstant: 336)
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

        idleView.onInsert = { [weak self] text in
            self?.textDocumentProxy.insertText(text)
        }
        idleView.onDelete = { [weak self] in
            self?.textDocumentProxy.deleteBackward()
        }
        idleView.onReturn = { [weak self] in
            self?.textDocumentProxy.insertText("\n")
        }
        idleView.onGlobe = { [weak self] in
            self?.advanceToNextInputMode()
        }
        idleView.onDictate = { [weak self] in
            self?.beginDictation()
        }
        idleView.onUndo = { [weak self] in
            self?.undoTapped()
        }
        idleView.onSettingsChanged = { [weak self] settings in
            guard let self else { return }
            self.settings = settings
            self.settingsStore.save(settings)
        }
        idleView.onMenuChanged = { [weak self] in
            self?.refreshUI()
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
        listeningView.onGlobe = { [weak self] in
            self?.advanceToNextInputMode()
        }
        listeningView.onOpenApp = { [weak self] in
            self?.openContainerApp()
        }
        listeningView.onRetry = { [weak self] in
            self?.beginDictation()
        }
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
        if snapshot.phase == .failed {
            heightConstraint?.constant = 392
        } else {
            heightConstraint?.constant = idleView.isMenuVisible && !listening ? 392 : 336
        }
    }

    private func beginDictation() {
        snapshot = store.loadSnapshot()
        lastURLOpenSucceeded = nil

        if snapshot.phase == .recording, usingDirectCapture {
            finishDictation()
            return
        }

        didInsertFinalResult = false

        if !hasFullAccess {
            failImmediately(KeyboardLaunchDiagnostics(hasFullAccess: false, appGroupAvailable: AppGroupConstants.isAppGroupAvailable).timeoutMessage)
            return
        }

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
                DarwinNotifier.post(DarwinNotificationName.command)
            }
            store.saveSnapshot(result.snapshot)
            snapshot = result.snapshot
            refreshUI()
            return
        }

        startDirectDictation()
    }

    private func startDirectDictation() {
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
        directDictation.start()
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
        snapshot.partialText = "Cleaning up..."
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
        do {
            let captured = try await directDictation.finish()
            let personalization = store.loadPersonalization()
            let hints = DictionaryCorrector().hints(from: personalization.dictionary)
            do {
                let raw = try await KeyboardSpeechTranscriber.transcribe(
                    fileURL: captured.url,
                    languageCode: settings.languageCode,
                    hints: hints
                )
                let cleaned = await cleanKeyboardTranscript(raw, personalization: personalization)
                insertDirectResult(cleaned)
                usingDirectCapture = false
            } catch {
                usingDirectCapture = false
                store.savePendingKeyboardAudio(fileName: captured.url.lastPathComponent)
                fallbackToContainerHandoff()
            }
        } catch {
            usingDirectCapture = false
            fallbackToContainerHandoff()
        }
    }

    private func cleanKeyboardTranscript(
        _ raw: String,
        personalization: (dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO])
    ) async -> String {
        let request = CleanupRequest(
            rawText: raw,
            tone: settings.defaultTone,
            context: settings.defaultContext,
            dictionary: personalization.dictionary,
            snippets: personalization.snippets,
            languageCode: settings.languageCode
        )
        if AppleFoundationCleanup.isAvailable {
            if let result = try? await AppleFoundationCleanupProvider().cleanup(request) {
                return result.text
            }
        }
        return LocalCleanupEngine().cleanup(request).text
    }

    private func insertDirectResult(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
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

    private func fallbackToContainerHandoff() {
        usingDirectCapture = false
        snapshot = store.loadSnapshot()
        let result = DictationFlow.keyboardMicTapped(
            snapshot: snapshot,
            languageCode: settings.languageCode,
            tone: settings.defaultTone,
            context: settings.defaultContext,
            quietMode: settings.quietModeDefault
        )
        if let command = result.command {
            store.saveCommand(command)
            DarwinNotifier.post(DarwinNotificationName.command)
        }
        var launching = result.snapshot
        launching.phase = .launching
        launching.updatedAt = Date()
        store.saveSnapshot(launching)
        snapshot = launching
        refreshUI()
        openContainerApp()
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
        store.saveLastInsertedText(snapshot.finalText.trimmingCharacters(in: .whitespacesAndNewlines))
        var next = snapshot
        next.phase = .idle
        next.partialText = ""
        next.finalText = ""
        next.audioLevel = 0
        store.saveSnapshot(next)
        snapshot = next
        refreshUI()
    }

    private func undoTapped() {
        let last = store.loadLastInsertedText()
        guard !last.isEmpty else { return }
        for _ in 0..<last.count {
            textDocumentProxy.deleteBackward()
        }
        if textDocumentProxy.documentContextBeforeInput?.last == " " {
            textDocumentProxy.deleteBackward()
        }
        store.saveLastInsertedText("")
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
