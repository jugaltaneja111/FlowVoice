import UIKit
import FlowVoiceCore

@objc(KeyboardViewController)
final class KeyboardViewController: UIInputViewController {
    private let store = AppGroupStore()
    private let settingsStore = SettingsStore.appGroupStore()
    private var snapshot = DictationSessionSnapshot()
    private var settings = FlowVoiceSettings.default
    private var isHolding = false
    private var pollTimer: Timer?

    private var stateObserver: DarwinNotificationObserver?
    private var resultObserver: DarwinNotificationObserver?
    private var heartbeatObserver: DarwinNotificationObserver?

    private let statusLabel = UILabel()
    private let dictateButton = UIButton(type: .system)
    private let languageButton = UIButton(type: .system)
    private let toneButton = UIButton(type: .system)
    private let quietButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)
    private let backspaceButton = UIButton(type: .system)
    private let spaceButton = UIButton(type: .system)
    private let returnButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)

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
        refreshUI()
    }

    deinit {
        pollTimer?.invalidate()
    }

    private func configureChrome() {
        view.backgroundColor = UIColor.secondarySystemBackground

        statusLabel.font = .preferredFont(forTextStyle: .footnote)
        statusLabel.textColor = .secondaryLabel
        statusLabel.numberOfLines = 2
        statusLabel.textAlignment = .center

        configure(dictateButton, title: "Dictate", image: "mic.fill", prominent: true)
        dictateButton.addTarget(self, action: #selector(dictateTapped), for: .touchUpInside)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(dictateHeld(_:)))
        hold.minimumPressDuration = 0.25
        dictateButton.addGestureRecognizer(hold)

        configure(languageButton, title: shortLanguage(), image: "globe")
        languageButton.addTarget(self, action: #selector(cycleLanguage), for: .touchUpInside)
        languageButton.showsMenuAsPrimaryAction = true
        languageButton.menu = languageMenu()

        configure(toneButton, title: settings.defaultTone.displayName, image: "textformat")
        toneButton.showsMenuAsPrimaryAction = true
        toneButton.menu = toneMenu()

        configure(quietButton, title: settings.quietModeDefault ? "Quiet On" : "Quiet", image: "ear")
        quietButton.addTarget(self, action: #selector(toggleQuiet), for: .touchUpInside)

        configure(undoButton, title: "Undo", image: "arrow.uturn.backward")
        undoButton.addTarget(self, action: #selector(undoTapped), for: .touchUpInside)

        configure(backspaceButton, title: "", image: "delete.left")
        backspaceButton.addTarget(self, action: #selector(backspaceTapped), for: .touchUpInside)

        configure(spaceButton, title: "space", image: nil)
        spaceButton.addTarget(self, action: #selector(spaceTapped), for: .touchUpInside)

        configure(returnButton, title: "return", image: nil)
        returnButton.addTarget(self, action: #selector(returnTapped), for: .touchUpInside)

        configure(globeButton, title: "", image: "globe")
        globeButton.addTarget(self, action: #selector(nextKeyboard), for: .touchUpInside)

        let top = UIStackView(arrangedSubviews: [languageButton, toneButton, quietButton, undoButton])
        top.axis = .horizontal
        top.spacing = 6
        top.distribution = .fillEqually

        let bottom = UIStackView(arrangedSubviews: [globeButton, backspaceButton, spaceButton, returnButton])
        bottom.axis = .horizontal
        bottom.spacing = 6
        bottom.distribution = .fill

        globeButton.widthAnchor.constraint(equalToConstant: 44).isActive = true
        backspaceButton.widthAnchor.constraint(equalToConstant: 52).isActive = true
        returnButton.widthAnchor.constraint(equalToConstant: 72).isActive = true

        let stack = UIStackView(arrangedSubviews: [statusLabel, dictateButton, top, bottom])
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            dictateButton.heightAnchor.constraint(equalToConstant: 48),
            view.heightAnchor.constraint(greaterThanOrEqualToConstant: 216)
        ])
    }

    private func configure(_ button: UIButton, title: String, image: String?, prominent: Bool = false) {
        var config = prominent ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
        config.title = title
        if let image {
            config.image = UIImage(systemName: image)
            config.imagePadding = 6
        }
        config.cornerStyle = .medium
        button.configuration = config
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
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
            self?.reloadSnapshot()
        }
    }

    private func reloadSnapshot() {
        snapshot = store.loadSnapshot()
        refreshUI()
        if snapshot.phase == .completed {
            insertCompletedTextIfNeeded()
        }
    }

    private func refreshUI() {
        languageButton.configuration?.title = shortLanguage()
        toneButton.configuration?.title = settings.defaultTone.displayName
        quietButton.configuration?.title = settings.quietModeDefault ? "Quiet On" : "Quiet"

        switch snapshot.phase {
        case .idle, .cancelled:
            statusLabel.text = snapshot.isContainerReady ? "Ready to dictate" : "Tap Dictate to start the FlowVoice session"
            dictateButton.configuration?.title = "Dictate"
            dictateButton.configuration?.image = UIImage(systemName: "mic.fill")
        case .launching:
            statusLabel.text = "Opening FlowVoice to start background audio…"
        case .ready:
            statusLabel.text = "Session ready. Tap Dictate and speak."
            dictateButton.configuration?.title = "Dictate"
        case .recording:
            statusLabel.text = snapshot.partialText.isEmpty ? "Listening…" : snapshot.partialText
            dictateButton.configuration?.title = "Stop"
            dictateButton.configuration?.image = UIImage(systemName: "stop.fill")
        case .processing:
            statusLabel.text = "Polishing dictation…"
            dictateButton.configuration?.title = "Working"
        case .completed:
            statusLabel.text = "Inserted cleaned text"
        case .failed:
            statusLabel.text = snapshot.errorMessage ?? "Dictation failed"
            dictateButton.configuration?.title = "Dictate"
        }
    }

    @objc private func dictateTapped() {
        if settings.holdToDictate { return }
        if snapshot.phase == .recording {
            send(.stop)
            return
        }
        beginDictation()
    }

    @objc private func dictateHeld(_ gesture: UILongPressGestureRecognizer) {
        guard settings.holdToDictate else { return }
        switch gesture.state {
        case .began:
            isHolding = true
            beginDictation()
        case .ended, .cancelled, .failed:
            if isHolding {
                isHolding = false
                send(.stop)
            }
        default:
            break
        }
    }

    private func beginDictation() {
        snapshot = store.loadSnapshot()
        if snapshot.isContainerReady {
            send(.start)
        } else {
            let command = DictationCommand(
                kind: .start,
                languageCode: settings.languageCode,
                tone: settings.defaultTone,
                context: settings.defaultContext,
                quietMode: settings.quietModeDefault
            )
            store.saveCommand(command)
            var launching = snapshot
            launching.phase = .launching
            launching.updatedAt = Date()
            store.saveSnapshot(launching)
            refreshUI()
            openContainerApp()
        }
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
            next.partialText = "Listening…"
            store.saveSnapshot(next)
        }
        reloadSnapshot()
    }

    private func insertCompletedTextIfNeeded() {
        snapshot = store.loadSnapshot()
        let text = snapshot.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard snapshot.phase == .completed, !text.isEmpty else { return }
        if store.loadLastInsertedText() == text, snapshot.updatedAt.timeIntervalSinceNow > -1.5 {
            // Avoid double insertion from poll + Darwin notification.
        }
        let insertion = needsLeadingSpace() ? " \(text)" : text
        textDocumentProxy.insertText(insertion)
        store.saveLastInsertedText(text)
        var next = snapshot
        next.phase = .idle
        next.partialText = ""
        next.finalText = ""
        store.saveSnapshot(next)
        refreshUI()
    }

    private func needsLeadingSpace() -> Bool {
        guard let before = textDocumentProxy.documentContextBeforeInput, let last = before.last else {
            return false
        }
        return !last.isWhitespace && !last.isNewline
    }

    @objc private func cycleLanguage() {
        languageButton.menu = languageMenu()
    }

    @objc private func toggleQuiet() {
        settings.quietModeDefault.toggle()
        settingsStore.save(settings)
        refreshUI()
    }

    @objc private func undoTapped() {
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

    @objc private func nextKeyboard() {
        advanceToNextInputMode()
    }

    @objc private func backspaceTapped() {
        textDocumentProxy.deleteBackward()
    }

    @objc private func spaceTapped() {
        textDocumentProxy.insertText(" ")
    }

    @objc private func returnTapped() {
        textDocumentProxy.insertText("\n")
    }

    private func languageMenu() -> UIMenu {
        let grouped = Dictionary(grouping: LanguageCatalog.all) { language in
            String(language.name.prefix(1)).uppercased()
        }
        let sections = grouped.keys.sorted().map { letter -> UIMenu in
            let actions = (grouped[letter] ?? []).map { language in
                UIAction(
                    title: language.name,
                    state: language.code == settings.languageCode ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    self.settings.languageCode = language.code
                    self.settingsStore.save(self.settings)
                    self.refreshUI()
                }
            }
            return UIMenu(title: letter, options: .displayInline, children: actions)
        }
        return UIMenu(title: "Language", children: sections)
    }

    private func toneMenu() -> UIMenu {
        let actions = ToneStyle.allCases.map { tone in
            UIAction(title: tone.displayName, state: tone == settings.defaultTone ? .on : .off) { [weak self] _ in
                guard let self else { return }
                self.settings.defaultTone = tone
                self.settingsStore.save(self.settings)
                self.refreshUI()
            }
        }
        return UIMenu(title: "Tone", children: actions)
    }

    private func shortLanguage() -> String {
        LanguageCatalog.language(for: settings.languageCode).code
    }

    private func openContainerApp() {
        let url = AppGroupConstants.dictateURL
        var responder: UIResponder? = self
        let selector = NSSelectorFromString("openURL:")
        while let current = responder {
            if current.responds(to: selector) {
                current.perform(selector, with: url)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}
