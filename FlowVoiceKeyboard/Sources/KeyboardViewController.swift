import OSLog
import UIKit
import Network
import FlowVoiceCore

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController {

    private let store = AppGroupStore()
    private let settingsStore = SettingsStore.appGroupStore()
    private let secrets = SharedSecretStore.makeDefault()
    private var snapshot = DictationSessionSnapshot()
    private var settings = FlowVoiceSettings.default
    private var pollTimer: Timer?
    private var lastInsertedSession: UUID?
    private var lastURLOpenSucceeded: Bool?
    private var usingDirectCapture = false
    /// When this keyboard first saw a finished dictation that it could not type yet.
    private var waitingSince: Date?
    private var checks: DispatchWorkItem?
    private var actionID: UUID?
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

    /// For "scratch that". It belongs to the process, because iOS can make a new keyboard between two dictations.
    private static var typed: ScratchThat.Typed?

    // Learning from corrections. The text around the cursor is compared in memory and never stored.
    private var dictated: String?
    private var watch: SpellingLearner.Session?
    private var watchStarted = Date()
    private var lastLook = Date()
    // The selected text while an edit instruction is being recorded.
    private var editTarget: String?
    /// The app was asked to open and this keyboard is still on screen, so it may not have opened.
    private var isOpeningApp = false
    private let log = Logger(subsystem: "com.jugaltaneja.flowvoice", category: "recording")
    private var openingSince: Date?
    private var isVisible = false
    private var ticks = 0
    /// The keyboards of this process. iOS makes a new one now and then and can keep the old ones running unseen.
    private static let alive = NSHashTable<KeyboardViewController>.weakObjects()
    private var lastTheme: KeyboardTheme?
    private var confirmingTheme = false

    // iOS otherwise adds a second microphone below the keys. It asks before the view loads.
    override var hasDictationKey: Bool { get { true } set { super.hasDictationKey = true } }

    override init(nibName: String?, bundle: Bundle?) {
        super.init(nibName: nibName, bundle: bundle)
        hasDictationKey = true
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        // Key clicks need an input view that allows them.
        let keys = ClickingInputView(frame: .zero, inputViewStyle: .keyboard)
        keys.allowsSelfSizing = true
        inputView = keys
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Self.alive.add(self)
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
        directDictation.onPause = { [weak self] in
            guard let self, self.usingDirectCapture else { return }
            self.snapshot.audioLevel = 0
            self.refreshUI()
        }
        directDictation.onPartial = { [weak self] text in
            guard let self, self.usingDirectCapture else { return }
            self.snapshot.partialText = text
            self.listeningView.apply(snapshot: self.snapshot)
        }
        refreshAppearance()
        refreshUI()
        startPolling()
        takeOverRecording()
        recoverStuckLaunchIfNeeded()
        // Contacts' names, and text shortcuts from iOS Settings. They stay in memory.
        requestSupplementaryLexicon { [weak self] lexicon in
            let entries = lexicon.entries.map { ($0.userInput, $0.documentText) }
            DispatchQueue.main.async { self?.useWords(entries) }
        }
    }

    private var lexicon: [(String, String)] = []
    private func useWords(_ entries: [(String, String)]? = nil) {
        if let entries { lexicon = entries }
        let shortcuts = lexicon.filter { $0.0.caseInsensitiveCompare($0.1) != .orderedSame }
        idleView.learn(words: lexicon.flatMap { [$0.0, $0.1] } + store.loadPersonalization().dictionary.map(\.term),
                       shortcuts: Dictionary(shortcuts.map { ($0.0.lowercased(), $0.1) }, uniquingKeysWith: { first, _ in first }))
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        store.saveKeyboardFullAccess(hasFullAccess)
        settings = settingsStore.load()
        isVisible = true
        KeyboardHost.register()
        if !usingDirectCapture { snapshot = store.loadSnapshot() }
        useWords()
        refreshAppearance()
        idleView.start()
        refreshUI()
        recoverStuckLaunchIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isVisible = true
        // A dictation may have been finished while no keyboard was on the screen.
        insertCompletedTextIfNeeded()
        refreshAppearance()
        idleView.refreshFromDocument()
        refreshUI()
        // iOS otherwise holds back touches near the screen's edge, where Q, A and delete are.
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { Self.noteMemory() }
    }

    /// For Diagnostics in the app: what iOS allows a keyboard differs by device and isn't documented.
    private static func noteMemory() {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        guard result == KERN_SUCCESS else { return }
        let used = Int(info.phys_footprint), left = os_proc_available_memory()
        AppGroupConstants.sharedDefaults.set("\(used >> 20) MB used" + (left > 0 ? " of \((used + left) >> 20) MB" : ""), forKey: "keyboard.memory")
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let height = wantedHeight
        if heightConstraint?.constant != height { heightConstraint?.constant = height }
    }

    private var wantedHeight: CGFloat {
        let width = view.bounds.width > 0 ? view.bounds.width : 393
        let keys = KeyboardSizes.fitting(width: width, tablet: KeyboardDevice.isTablet).total + (idleView.isHidden ? 0 : idleView.extraHeight)
        let needsButtons = snapshot.phase == .failed || (usingDirectCapture && directDictation.isPaused)
        return needsButtons && width < 500 ? max(keys, 320) : keys
    }

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        KeyboardHost.read()
        refreshAppearance()
        idleView.refreshFromDocument()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        refreshAppearance()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isVisible = false
        // The app did open, or the person left. Do not start recording here later.
        if isOpeningApp { AppOpening.end() }
        isOpeningApp = false
        idleView.stop()
        stopWatching()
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

        let height = view.heightAnchor.constraint(equalToConstant: wantedHeight)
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

        idleView.onDismiss = { [weak self] in self?.dismissKeyboard() }
        idleView.document = { [weak self] in self?.textDocumentProxy }
        idleView.pad.globeButton.addTarget(self, action: #selector(handleInputModeList(from:with:)), for: .allTouchEvents)
        idleView.drawerStatus = { [weak self] in
            self?.drawerSummary() ?? KeyboardDrawerStatus(summary: "On-device Apple Speech", status: "Keyboard ready")
        }
        idleView.selectedText = { [weak self] in self?.textDocumentProxy.selectedText }
        idleView.replaceSelection = { [weak self] original, replacement in
            guard let self, self.textDocumentProxy.selectedText == original else { return }
            self.textDocumentProxy.insertText(replacement)
            self.idleView.offerUndo("Edited", of: replacement, replaced: original)
        }
        // Taking the text out again is not a correction to learn from.
        idleView.onUndo = { [weak self] in
            self?.checks?.cancel()
            self?.watch = nil
            self?.dictated = nil
            self?.forgetTyped()
        }
        idleView.onType = { [weak self] in self?.forgetTyped() }
        idleView.onVoiceEdit = { [weak self] in
            self?.beginVoiceEdit()
        }
        idleView.onAction = { [weak self] action in self?.begin(action) }
        idleView.lastDictation = { [weak self] in
            guard let self, KeyboardHistoryInbox.enabled, let text = Optional(self.store.loadLastInsertedText()), !text.isEmpty else { return nil }
            return { [weak self] in self?.insert(DictationSessionSnapshot(phase: .completed, finalText: text), waited: 0) }
        }
        idleView.voiceEditService = { [weak self] in
            self?.voiceEdit().provider?.label
        }
        idleView.onDictate = { [weak self] in
            self?.beginDictation()
        }
        idleView.onSettingsChanged = { [weak self] settings in
            guard let self else { return }
            var fresh = self.settingsStore.load()
            KeyboardAutomation.set(nil)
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
        idleView.apply(settings: displaySettings)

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
            guard let self else { return }
            if self.usingDirectCapture, self.directDictation.isPaused {
                self.directDictation.resume()
                self.refreshUI()
            } else { self.beginDictation() }
        }
    }

    private func refreshAppearance() {
        let theme = KeyboardTheme.resolve(
            appearance: textDocumentProxy.keyboardAppearance ?? .default,
            trait: traitCollection
        )
        if lastTheme == nil { apply(theme) } else if theme != lastTheme { confirmTheme() }
        idleView.apply(traits: KeyboardFieldTraits(textDocumentProxy), globe: needsInputModeSwitchKey)
        idleView.apply(settings: displaySettings)
    }

    private func apply(_ theme: KeyboardTheme) {
        lastTheme = theme
        view.backgroundColor = theme.background
        idleView.apply(theme: theme)
        listeningView.apply(theme: theme)
    }

    /// iOS switches between light and dark for a moment when an app is left, to take its pictures for the
    /// app switcher. Following that would leave the wrong colours for the return, so a change has to last.
    private func confirmTheme() {
        guard !confirmingTheme else { return }
        confirmingTheme = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.confirmingTheme = false
            let theme = KeyboardTheme.resolve(appearance: self.textDocumentProxy.keyboardAppearance ?? .default, trait: self.traitCollection)
            if self.isVisible, theme != self.lastTheme { self.apply(theme) }
        }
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
            guard let self else { return }
            self.ticks += 1
            // Notifications bring news at once. While nothing is recorded, looking twice a second is enough.
            if self.snapshot.phase != .idle || self.ticks % 4 == 0 { self.reloadSnapshot() }
            self.lookForCorrections()
            if self.isVisible, self.ticks % 4 == 0 { KeyboardHost.read() }
            // iOS does not always announce the change back.
            if self.isVisible, self.ticks % 4 == 0,
               KeyboardTheme.resolve(appearance: self.textDocumentProxy.keyboardAppearance ?? .default, trait: self.traitCollection) != self.lastTheme {
                self.confirmTheme()
            }
        }
    }

    private func recoverStuckLaunchIfNeeded() {
        guard !usingDirectCapture else { return }
        snapshot = store.loadSnapshot()
        if DictationFlow.shouldTimeoutLaunch(snapshot: snapshot) { launchTimedOut() }
    }

    /// The app did not start recording in time.
    private func launchTimedOut() {
        // It did open, and may be about to return here: a second recording would get in its way.
        if let openingSince, !AppOpening.endedKeyboard, Date().timeIntervalSince(openingSince) < 12 { return }
        // Still on its way. The first start after a while can take this long.
        if isOpeningApp, let openingSince, Date().timeIntervalSince(openingSince) < Self.patience { return }
        openingSince = nil
        if isOpeningApp, isVisible {
            isOpeningApp = false
            AppOpening.end()
            startDirectDictation()
        } else { resetToIdle() }
    }

    private static var patience: TimeInterval {
        #if MICCHECK
        if let root = AppGroupConstants.containerURL, FileManager.default.fileExists(atPath: root.appendingPathComponent("mic-check.impatient").path) { return 0 }
        #endif
        return 7
    }

    private func resetToIdle() {
        snapshot.phase = .idle
        snapshot.partialText = ""
        snapshot.finalText = ""
        snapshot.errorMessage = nil
        snapshot.audioLevel = 0
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
    }

    /// Continues with a recording whose process iOS has ended: this keyboard's own, or the app's.
    private func takeOverRecording() {
        guard !usingDirectCapture, DictationFlow.isAbandoned(store.loadSnapshot()) else { return }
        snapshot = store.loadSnapshot()
        let appIsReady = snapshot.isContainerReady
        guard snapshot.phase == .recording, let open = store.loadOpenRecording(), let container = AppGroupConstants.containerURL,
              directDictation.adopt(container.appendingPathComponent(open.fileName)) else {
            store.saveOpenRecording(nil)
            if store.loadPendingKeyboardAudio() != nil {
                failImmediately("Couldn’t transcribe. Your recording is saved. Tap Open FlowVoice to try again.")
            } else if appIsReady {
                failImmediately("FlowVoice did not start recording. Tap Retry.")
            } else { resetToIdle() }
            return
        }
        // A new identity tells the app, should it wake up again, to leave the file alone.
        snapshot.sessionID = UUID()
        store.saveSnapshot(snapshot)
        store.saveOpenRecording(OpenRecording(fileName: open.fileName, sessionID: snapshot.sessionID))
        usingDirectCapture = true
        log.notice("The keyboard took over a recording")
        refreshUI()
    }

    private func reloadSnapshot() {
        if usingDirectCapture, let open = store.loadOpenRecording(), open.sessionID != snapshot.sessionID {
            // FlowVoice did open after all and records now.
            log.notice("FlowVoice records instead of the keyboard")
            directDictation.cancel()
            usingDirectCapture = false
        }
        // A keyboard that is off the screen must not touch the dictation of the one that is on it.
        if usingDirectCapture || !isOnScreen { return }
        let wasTranscribing = snapshot.phase == .processing
        snapshot = store.loadSnapshot()
        if wasTranscribing, snapshot.phase == .idle { sayNothingWasHeard() }
        if DictationFlow.isAbandoned(snapshot) { return takeOverRecording() }
        let meter = store.loadMeter()
        snapshot.audioLevel = meter.level
        if !meter.routeName.isEmpty {
            snapshot.inputRouteName = meter.routeName
        }
        if DictationFlow.shouldTimeoutLaunch(snapshot: snapshot, timeout: min(AppGroupConstants.launchTimeout, Self.patience)) {
            launchTimedOut()
            return
        }
        if snapshot.phase == .launching, snapshot.isContainerReady {
            refreshUI()
            return
        }
        if DictationFlow.shouldStartAgain(snapshot) {
            send(.start)
            return
        }
        refreshUI()
        if snapshot.phase == .completed {
            insertCompletedTextIfNeeded()
        }
    }

    private func sayNothingWasHeard() {
        idleView.showNotice("No speech was heard", action: nil, seconds: 5) {}
    }

    private func refreshUI() {
        let listening = snapshot.phase == .recording
            || snapshot.phase == .processing
            || snapshot.phase == .launching
            || snapshot.phase == .ready
            || snapshot.phase == .failed
        idleView.isHidden = listening
        listeningView.isHidden = !listening
        idleView.apply(settings: displaySettings)
        if listening { listeningView.apply(snapshot: snapshot, paused: usingDirectCapture && directDictation.isPaused) }
        let height = wantedHeight
        if heightConstraint?.constant != height { heightConstraint?.constant = height }
    }

    private func beginDictation() {
        // Whoever presses the button sees this keyboard, whatever iOS has said about it.
        isVisible = true
        stopWatching()
        editTarget = nil
        snapshot = store.loadSnapshot()
        lastURLOpenSucceeded = nil
        fallbackNote = nil

        if snapshot.phase == .recording, usingDirectCapture {
            finishDictation()
            return
        }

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

        // The app can record while the screen is off, which a keyboard cannot.
        settings = settingsStore.load()
        if settings.recordThroughApp, AppGroupConstants.isAppGroupAvailable, !AppOpening.endedKeyboard {
            usingDirectCapture = false
            let result = DictationFlow.keyboardMicTapped(
                snapshot: snapshot, languageCode: settings.languageCode, tone: settings.defaultTone,
                context: settings.defaultContext, quietMode: settings.quietModeDefault)
            if result.shouldOpenContainerApp, let command = result.command {
                store.saveCommand(command)
                store.saveSnapshot(result.snapshot)
                snapshot = result.snapshot
                isOpeningApp = true
                openingSince = Date()
                refreshUI()
                AppOpening.begin()
                openContainerApp()
                return
            }
        }
        startDirectDictation()
    }

    private func startDirectDictation() {
        log.notice("The keyboard records by itself")
        settings = settingsStore.load()
        usingDirectCapture = true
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
        do {
            try directDictation.start(
                settings: settings,
                apiKey: apiKey,
                // Quiet speech is made louder once it is complete.
                useRealtime: resolution.useElevenLabs && settings.elevenLabs.keyboardMode == .realtime && !settings.quietModeDefault,
                keyterms: hints
            )
            // Lets another process finish the recording. An edit instruction is not worth keeping.
            store.saveOpenRecording(editTarget == nil ? directDictation.fileName.map { OpenRecording(fileName: $0, sessionID: snapshot.sessionID) } : nil)
        } catch {
            usingDirectCapture = false
            failImmediately("Not enough space to record. Free some storage and try again.")
        }
    }

    private func finishDictation() {
        if usingDirectCapture {
            let selected = editTarget
            Task {
                if let selected { await finishVoiceEdit(selected) } else { await finishDirectDictation() }
            }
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
            // From here on the file is kept for another try, also if iOS ends the keyboard.
            store.savePendingKeyboardAudio(fileName: captured.url.lastPathComponent)
            store.saveOpenRecording(nil)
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
                if KeyboardHistoryInbox.enabled, !ScratchThat.isCommand(cleaned), !WritingPlan.isFormatting(cleaned) {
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
                store.clearPendingKeyboardAudio()
                usingDirectCapture = false
            } catch {
                usingDirectCapture = false
                if KeyboardSpeechOutcome.isEmpty(error) {
                    try? FileManager.default.removeItem(at: captured.url)
                    store.clearPendingKeyboardAudio()
                    endSilentCapture()
                    return sayNothingWasHeard()
                }
                if case AppTranscription.required(let message) = error {
                    failImmediately(message)
                } else {
                    failImmediately("Couldn’t transcribe. Open FlowVoice to retry this recording.")
                }
            }
        } catch {
            usingDirectCapture = false
            if KeyboardSpeechOutcome.isEmpty(error) {
                endSilentCapture()
                return sayNothingWasHeard()
            }
            failImmediately("Recording unavailable. Tap Retry or open FlowVoice.")
        }
    }

    private enum AppTranscription: Error { case required(String) }

    private func endSilentCapture() {
        directDictation.cancel()
        store.saveOpenRecording(nil)
        usingDirectCapture = false
        resetToIdle()
    }

    private func transcribeCapturedAudio(
        _ captured: (url: URL, duration: TimeInterval, realtimeText: String?),
        hints: [String]
    ) async throws -> (String, String) {
        if let realtime = captured.realtimeText?.trimmingCharacters(in: .whitespacesAndNewlines), !realtime.isEmpty {
            return (realtime, "ElevenLabs · Realtime")
        }
        // A keyboard has little memory, so only up to five minutes.
        let louder = settings.quietModeDefault ? QuietSpeech.louder(captured.url, longest: 300) : nil
        defer { if let louder { try? FileManager.default.removeItem(at: louder) } }
        let recording = louder ?? captured.url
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
            throw AppTranscription.required("The key is available in FlowVoice. Tap Open FlowVoice to transcribe this recording.")
        }
        if resolution.useElevenLabs {
            do {
                let result = try await ElevenLabsClient().transcribeBatch(
                    settings: settings.elevenLabs,
                    apiKey: apiKey,
                    fileURL: recording,
                    mimeType: "audio/wav",
                    languageCode: settings.languageCode,
                    diarize: false,
                    keyterms: hints
                )
                return (result.text, "ElevenLabs · Batch")
            } catch {
                if KeyboardSpeechOutcome.isEmpty(error) { throw error }
                fallbackNote = "ElevenLabs was unavailable, so FlowVoice used on-device speech."
            }
        }
        if let model = settings.activeOfflineModel(forKeyboard: true), AppGroupConstants.isAppGroupAvailable {
            throw AppTranscription.required("Recording saved. Tap Open FlowVoice to transcribe it with \(model.name).")
        }
        let localText = try await KeyboardSpeechTranscriber.transcribe(
            fileURL: recording,
            languageCode: settings.languageCode,
            hints: hints
        )
        return (localText, "Apple Speech · On device")
    }

    private var displaySettings: FlowVoiceSettings {
        var value = settings
        value.writingMode = KeyboardAutomation.current() ?? settings.writingMode
        return value
    }

    private func cleanKeyboardTranscript(
        _ raw: String,
        personalization: (dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO])
    ) async -> String {
        let plan = WritingPlan(raw, mode: displaySettings.writingMode, commands: settings.voiceCommands, englishLetters: settings.englishLetters,
                               tone: settings.defaultTone, context: settings.defaultContext)
        return await plan.cleanLocally(dictionary: personalization.dictionary, snippets: personalization.snippets,
                                       language: settings.languageCode, instructions: settings.writingInstructions)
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
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        insertCompletedTextIfNeeded()
    }

    private func cancelDictation() {
        editTarget = nil
        if isOpeningApp { AppOpening.end() }
        isOpeningApp = false
        if usingDirectCapture {
            directDictation.cancel()
            store.saveOpenRecording(nil)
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
        if let selected = editTarget, !usingDirectCapture, snapshot.phase == .completed {
            // The app has transcribed an edit instruction.
            let instruction = snapshot.finalText
            snapshot.phase = .processing
            snapshot.finalText = ""
            snapshot.partialText = "Editing..."
            snapshot.updatedAt = Date()
            store.saveSnapshot(snapshot)
            usingDirectCapture = true
            refreshUI()
            Task { await edit(selected, saying: { instruction }) }
            return
        }
        let typed = store.loadLastInsertedSession() ?? lastInsertedSession
        let waited = waitingSince.map { Date().timeIntervalSince($0) } ?? 0
        switch DictationDelivery.next(snapshot, typed: typed, onScreen: isOnScreen, connected: isConnected, waited: waited) {
        case .nothing: waitingSince = nil
        case .wait: if isOnScreen, waitingSince == nil { waitingSince = Date() }
        case .type:
            let done = snapshot
            if scratches(done) { scratch(done) } else {
                settle(done)
                insert(done, waited: waited)
            }
        case .offer:
            let old = snapshot
            if scratches(old) { return settle(old, isDictation: false) }
            settle(old)
            idleView.showNotice("Dictation not typed yet", action: "Insert", seconds: 60) { [weak self] in self?.insert(old, waited: 0) }
        }
    }

    private var isOnScreen: Bool { isVisible && viewIfLoaded?.window != nil }

    /// iOS names the text box only once the keyboard is connected to it. Read this way because the name can be missing,
    /// although the declaration says that it cannot, and that would end the keyboard.
    private var isConnected: Bool {
        let name = NSSelectorFromString("documentIdentifier")
        guard let proxy = textDocumentProxy as? NSObject, proxy.responds(to: name) else { return true }
        return proxy.perform(name) != nil
    }

    private var look: DictationDelivery.Look {
        let proxy = textDocumentProxy
        return .init(before: proxy.documentContextBeforeInput, after: proxy.documentContextAfterInput, selected: proxy.selectedText, hasText: proxy.hasText)
    }

    /// This dictation has been dealt with, here or in another keyboard.
    private func settle(_ done: DictationSessionSnapshot, isDictation: Bool = true) {
        waitingSince = nil
        lastInsertedSession = done.sessionID
        store.saveLastInsertedSession(done.sessionID)
        if isDictation { store.saveLastInsertedText(KeyboardHistoryInbox.enabled ? done.finalText.trimmingCharacters(in: .whitespacesAndNewlines) : "") }
        var next = done
        next.phase = .idle
        next.partialText = ""
        next.finalText = ""
        next.audioLevel = 0
        store.saveSnapshot(next)
        snapshot = next
        refreshUI()
    }

    /// For a dictation that is settled already, so this is safe to do again.
    private func insert(_ done: DictationSessionSnapshot, waited: TimeInterval) {
        let old = look
        let text = KeyboardTranscriptInsertion.decide(snapshot: done, lastInsertedSession: nil, documentContextBeforeInput: old.before).text
        let replaced = old.selected.flatMap { $0.isEmpty ? nil : $0 }
        let connected = isConnected
        textDocumentProxy.insertText(text)
        let last = ScratchThat.Typed(text: text, replaced: replaced, app: KeyboardHost.current)
        Self.typed = last
        store.saveTyped(last)
        startWatching(text)
        idleView.offerUndo("Text added", of: text, replaced: replaced)
        idleView.refreshFromDocument()
        checkArrival(of: text, from: old, again: done, .init(arrival: .unknown, waited: waited, connected: connected, keyboards: Self.alive.allObjects.count))
    }

    // MARK: Scratch that
    private func scratches(_ done: DictationSessionSnapshot) -> Bool {
        displaySettings.writingMode != .verbatim && ScratchThat.isCommand(done.finalText)
    }

    private func forgetTyped() {
        guard Self.typed != nil || store.loadTyped() != nil else { return }
        Self.typed = nil
        store.saveTyped(nil)
    }

    /// Takes out the last dictation, but only when it still stands in front of the cursor and nothing was typed since.
    private func scratch(_ done: DictationSessionSnapshot) {
        settle(done, isDictation: false)
        let typed = Self.typed ?? store.loadTyped()
        let selected = textDocumentProxy.selectedText ?? ""
        #if MICCHECK
        // A simulator needs a minute for each dictation.
        let window: TimeInterval = 600, seconds: TimeInterval = 60
        #else
        let window = ScratchThat.window, seconds: TimeInterval = 10
        #endif
        let can = selected.isEmpty && ScratchThat.canRemove(typed, app: KeyboardHost.current, before: textDocumentProxy.documentContextBeforeInput ?? "", within: window)
        log.notice("Scratch that: \(can ? "removing" : "nothing to remove", privacy: .public), \(typed.map { Int(-$0.at.timeIntervalSinceNow) } ?? -1, privacy: .public) s after typing")
        guard let typed, can else {
            idleView.showNotice("No dictation to remove", action: "Type it", seconds: seconds) { [weak self] in self?.insert(done, waited: 0) }
            return
        }
        idleView.undo(typed.text, replaced: typed.replaced)
    }

    /// Looks a few times whether the text box has the dictation, because apps report it late. When it clearly does not,
    /// a button types it again. It is never typed again by itself: an app can be later still.
    private func checkArrival(of text: String, from old: DictationDelivery.Look, again done: DictationSessionSnapshot, _ report: DeliveryReport, after delays: [TimeInterval] = [0.3, 0.7, 1.5]) {
        checks?.cancel()
        guard let delay = delays.first else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            var report = report
            // A keyboard that has left the screen sees nothing any more.
            report.arrival = self.isOnScreen ? DictationDelivery.arrival(of: text, from: old, to: self.look) : .unknown
            if report.arrival != .arrived, self.isOnScreen, delays.count > 1 {
                return self.checkArrival(of: text, from: old, again: done, report, after: Array(delays.dropFirst()))
            }
            AppGroupConstants.sharedDefaults.set(report.line(), forKey: DeliveryReport.key)
            self.log.notice("Dictation: \(report.line(), privacy: .public)")
            guard report.arrival == .missing, !self.idleView.hasTyped else { return }
            self.stopWatching()
            self.idleView.showNotice("Text didn’t arrive", action: "Insert again", seconds: 60) { [weak self] in self?.insert(done, waited: 0) }
        }
        checks = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Learning from corrections
    private func startWatching(_ text: String) {
        settings = settingsStore.load()
        watch = nil
        dictated = settings.learnFromCorrections && !WritingPlan.isFormatting(text) ? text : nil
        watchStarted = Date()
        lastLook = watchStarted
    }

    private func lookForCorrections() {
        guard let dictated, Date().timeIntervalSince(lastLook) >= 0.36 else { return }
        lastLook = Date()
        let elapsed = lastLook.timeIntervalSince(watchStarted)
        guard elapsed < 60 else { return stopWatching() }
        let before = textDocumentProxy.documentContextBeforeInput ?? ""
        let field = before + (textDocumentProxy.selectedText ?? "") + (textDocumentProxy.documentContextAfterInput ?? "")
        if watch == nil {
            // An app shows a keyboard only part of a long text.
            let visible = SpellingLearner.visible(dictated, before: before)
            guard !visible.isEmpty else {
                if elapsed > 3 { stopWatching() }
                return
            }
            watch = SpellingLearner.Session(dictated: visible)
        }
        guard let watch else { return }
        learn(watch.look(field, at: elapsed))
        if watch.isOver { stopWatching() }
    }

    private func stopWatching() {
        let last = watch?.end() ?? []
        watch = nil
        dictated = nil
        learn(last)
    }

    private func learn(_ fixes: [SpellingLearner.Fix]) {
        for fix in fixes {
            let learned = LearnedInbox.learned()
            guard let lesson = SpellingLearner.lesson(fix, rules: SpellingLearner.rules(store.loadPersonalization().dictionary),
                                                      learned: { learned.contains($0.lowercased()) }) else { continue }
            guard keep(lesson) else { continue }
            idleView.showNotice(lesson.message) { [weak self] in _ = self?.keep(lesson.undone) }
        }
    }

    /// Uses the change here at once, and leaves it for the app to add to the dictionary.
    private func keep(_ lesson: SpellingLearner.Lesson) -> Bool {
        guard let root = AppGroupConstants.containerURL, (try? LearnedInbox(root: root).add(lesson)) != nil else { return false }
        LearnedInbox.note(lesson)
        let current = store.loadPersonalization()
        store.savePersonalization(dictionary: SpellingLearner.apply(lesson, to: current.dictionary), snippets: current.snippets)
        return true
    }

    // MARK: Editing selected text by voice
    private func voiceEdit() -> VoiceEdit {
        let key = (try? secrets.get(account: settings.apiKeyAccount)) ?? ""
        return VoiceEdit(settings: settings, apiKey: key, isOnline: isOnline)
    }

    /// The selected text, or nil after saying why it cannot be edited.
    private func textToEdit() -> String? {
        settings = settingsStore.load()
        var problem: String?
        let selected = textDocumentProxy.selectedText ?? ""
        if selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { problem = "Select text in the current app first." }
        else if selected.count > VoiceEdit.limit { problem = "Select up to 2,000 characters." }
        else if !hasFullAccess { problem = "Turn on Full Access for FlowVoice in iOS Settings." }
        else if voiceEdit().provider == nil { problem = "Needs Apple Intelligence, or an OpenAI or Groq key in FlowVoice settings." }
        guard let problem else { return selected }
        idleView.showEditMessage(problem)
        return nil
    }

    /// Proofreads or translates the selected text and shows the result, to be replaced or not.
    private func begin(_ action: VoiceEdit.Action) {
        guard let selected = textToEdit() else { return }
        let edit = voiceEdit(), service = edit.provider?.label ?? "", id = UUID()
        actionID = id
        idleView.showEditMessage("\(action.progress) · \(service)…")
        Task {
            var message: String?, result = ""
            do {
                result = try await edit.apply(action, to: selected)
                if result == selected { message = action.unchanged }
            } catch { message = "Nothing was changed. " + error.localizedDescription }
            // Closed, or another one was chosen meanwhile.
            guard actionID == id, idleView.isMenuVisible else { return }
            actionID = nil
            if let message { idleView.showEditMessage(message) } else { idleView.showEdit(selected, result, by: service) }
        }
    }

    private func beginVoiceEdit() {
        actionID = nil
        guard let selected = textToEdit() else { return }
        snapshot = store.loadSnapshot()
        stopWatching()
        editTarget = selected
        fallbackNote = nil
        if snapshot.isContainerReady {
            // The app has the microphone, so it records the instruction.
            var result = DictationFlow.keyboardMicTapped(
                snapshot: snapshot, languageCode: settings.languageCode, tone: settings.defaultTone,
                context: settings.defaultContext, quietMode: settings.quietModeDefault)
            result.command?.isInstruction = true
            guard let command = result.command, command.kind == .start else { return }
            store.saveCommand(command)
            store.saveSnapshot(result.snapshot)
            DarwinNotifier.post(DarwinNotificationName.command)
            snapshot = result.snapshot
            return refreshUI()
        }
        startDirectDictation()
    }

    private func finishVoiceEdit(_ selected: String) async {
        snapshot.phase = .processing
        snapshot.partialText = "Editing..."
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        refreshUI()
        await edit(selected) {
            let captured = try await self.directDictation.finish()
            // An instruction is not a dictation, so nothing is kept for a retry.
            defer { try? FileManager.default.removeItem(at: captured.url) }
            let hints = DictionaryCorrector().hints(from: self.store.loadPersonalization().dictionary)
            do { return try await self.transcribeCapturedAudio(captured, hints: hints).0 }
            catch AppTranscription.required {
                return try await KeyboardSpeechTranscriber.transcribe(fileURL: captured.url, languageCode: self.settings.languageCode, hints: hints)
            }
        }
    }

    private func edit(_ selected: String, saying: () async throws -> String) async {
        var message = "Could not edit. Nothing was changed."
        var result: String?
        let edit = voiceEdit()
        do {
            let instruction = try await saying().trimmingCharacters(in: .whitespacesAndNewlines)
            guard !instruction.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
            guard editTarget == selected else { return }
            let text = try await edit.apply(instruction, to: selected)
            if text == selected { message = "Nothing to change for “\(instruction)”." } else { result = text }
        } catch {
            if KeyboardSpeechOutcome.isEmpty(error) { message = "No speech was heard. Try again." }
        }
        // Cancelled, or another recording started meanwhile.
        guard editTarget == selected else { return }
        editTarget = nil
        endSilentCapture()
        if let result { idleView.showEdit(selected, result, by: edit.provider?.label ?? "") } else { idleView.showEditMessage(message) }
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
        KeyboardHost.read()
        HostProcess.set(HostProcess.number(of: self, "_hostProcessIdentifier"))
        // Once only: a second request could bring FlowVoice back after it has returned here.
        if KeyboardURLOpener.openViaResponderChain(url, from: self) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                guard let self, self.isOpeningApp, self.isVisible, AppOpening.endedKeyboard else { return }
                self.openContainerAppAnotherWay(url)
            }
        } else { openContainerAppAnotherWay(url) }
    }

    private func openContainerAppAnotherWay(_ url: URL) {
        urlOpener.open(url, extensionContext: extensionContext) { [weak self] success in
            DispatchQueue.main.async {
                guard let self else { return }
                self.lastURLOpenSucceeded = success || KeyboardURLOpener.openViaResponderChain(url, from: self)
                if self.lastURLOpenSucceeded == false {
                    if self.isOpeningApp { self.launchTimedOut() } else { self.failLaunch() }
                }
            }
        }
    }
}

private final class ClickingInputView: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
}
