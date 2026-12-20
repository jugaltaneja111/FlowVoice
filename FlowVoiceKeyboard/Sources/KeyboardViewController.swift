import UIKit
import FlowVoiceCore

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController {
    private let store = AppGroupStore()
    private let settingsStore = SettingsStore.appGroupStore()
    private var snapshot = DictationSessionSnapshot()
    private var settings = FlowVoiceSettings.default
    private var pollTimer: Timer?
    private var launchStartedAt: Date?
    private var lastInsertedSession: UUID?

    private var stateObserver: DarwinNotificationObserver?
    private var resultObserver: DarwinNotificationObserver?
    private var heartbeatObserver: DarwinNotificationObserver?

    private let idleView = KeyboardIdleView()
    private let listeningView = KeyboardListeningView()
    private var heightConstraint: NSLayoutConstraint?

    override func viewDidLoad() {
        super.viewDidLoad()
        store.markKeyboardSeen()
        settings = settingsStore.load()
        snapshot = store.loadSnapshot()
        configureChrome()
        observeIPC()
        refreshUI()
        startPolling()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        settings = settingsStore.load()
        snapshot = store.loadSnapshot()
        idleView.needsGlobe = needsInputModeSwitchKey
        listeningView.needsGlobe = needsInputModeSwitchKey
        refreshUI()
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

    private func reloadSnapshot() {
        snapshot = store.loadSnapshot()
        let meter = store.loadMeter()
        snapshot.audioLevel = meter.level
        if !meter.routeName.isEmpty {
            snapshot.inputRouteName = meter.routeName
        }
        if snapshot.phase == .launching,
           let launchStartedAt,
           Date().timeIntervalSince(launchStartedAt) > AppGroupConstants.launchTimeout,
           !snapshot.isContainerReady {
            snapshot = DictationFlow.launchTimedOut(snapshot: snapshot)
            store.saveSnapshot(snapshot)
        }
        if snapshot.phase == .launching, snapshot.isContainerReady {
            // The container app consumes the pending start command after the URL handoff.
            refreshUI()
            return
        }
        if snapshot.phase == .ready, snapshot.isContainerReady, launchStartedAt != nil {
            send(.start)
            launchStartedAt = nil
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
        heightConstraint?.constant = idleView.isMenuVisible && !listening ? 392 : 336
    }

    private func beginDictation() {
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
        store.saveSnapshot(result.snapshot)
        snapshot = result.snapshot
        if result.shouldOpenContainerApp {
            launchStartedAt = Date()
            refreshUI()
            openContainerApp()
        } else {
            launchStartedAt = nil
            refreshUI()
        }
    }

    private func finishDictation() {
        snapshot = store.loadSnapshot()
        let transition = DictationFlow.finish(snapshot: snapshot)
        store.saveCommand(transition.1)
        store.saveSnapshot(transition.0)
        DarwinNotifier.post(DarwinNotificationName.command)
        snapshot = transition.0
        refreshUI()
    }

    private func cancelDictation() {
        snapshot = store.loadSnapshot()
        if snapshot.phase == .launching || snapshot.phase == .failed {
            var idle = snapshot
            idle.phase = .idle
            idle.partialText = ""
            idle.errorMessage = nil
            store.saveSnapshot(idle)
            launchStartedAt = nil
            snapshot = idle
            refreshUI()
            return
        }
        let transition = DictationFlow.cancel(snapshot: snapshot)
        store.saveCommand(transition.1)
        store.saveSnapshot(transition.0)
        DarwinNotifier.post(DarwinNotificationName.command)
        launchStartedAt = nil
        snapshot = transition.0
        var idle = snapshot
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
        let text = snapshot.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard snapshot.phase == .completed, !text.isEmpty else { return }
        if lastInsertedSession == snapshot.sessionID { return }
        lastInsertedSession = snapshot.sessionID
        let insertion = needsLeadingSpace() ? " \(text)" : text
        textDocumentProxy.insertText(insertion)
        store.saveLastInsertedText(text)
        var next = snapshot
        next.phase = .idle
        next.partialText = ""
        next.finalText = ""
        next.audioLevel = 0
        store.saveSnapshot(next)
        snapshot = next
        refreshUI()
    }

    private func needsLeadingSpace() -> Bool {
        guard let before = textDocumentProxy.documentContextBeforeInput, let last = before.last else {
            return false
        }
        return !last.isWhitespace && !last.isNewline
    }

    private func undoTapped() {
        let last = store.loadLastInsertedText()
        guard !last.isEmpty else { return }
        for _ in 0..<last.count {
            textDocumentProxy.deleteBackward()
        }
        if needsLeadingSpace() == false, textDocumentProxy.documentContextBeforeInput?.last == " " {
            textDocumentProxy.deleteBackward()
        }
        store.saveLastInsertedText("")
    }

    private func openContainerApp() {
        let url = AppGroupConstants.dictateURL
        if openURLViaResponderChain(url) {
            return
        }
        extensionContext?.open(url) { [weak self] success in
            guard !success else { return }
            DispatchQueue.main.async {
                guard let self else { return }
                var failed = self.store.loadSnapshot()
                failed.phase = .failed
                failed.errorMessage = "Open FlowVoice to start background audio, then return to this keyboard."
                self.store.saveSnapshot(failed)
                self.snapshot = failed
                self.refreshUI()
            }
        }
    }

    /// Keyboard extensions cannot call UIApplication.shared. Walk the responder
    /// chain and invoke the modern openURL:options:completionHandler: selector.
    @discardableResult
    private func openURLViaResponderChain(_ url: URL) -> Bool {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current !== self, current.responds(to: selector) {
                typealias OpenURLFunction = @convention(c) (
                    AnyObject,
                    Selector,
                    NSURL,
                    NSDictionary,
                    (@convention(block) (Bool) -> Void)?
                ) -> Void
                let implementation = current.method(for: selector)
                let function = unsafeBitCast(implementation, to: OpenURLFunction.self)
                function(current, selector, url as NSURL, NSDictionary(), nil)
                return true
            }
            responder = current.next
        }
        return false
    }
}
