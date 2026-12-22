import UIKit
import FlowVoiceCore

struct KeyboardDrawerStatus {
    var summary: String
    var status: String
}

final class KeyboardIdleView: UIView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }

    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onDeleteWord: (() -> Void)?
    var onReturn: (() -> Void)?
    var selectedText: (() -> String?)?
    var replaceSelection: ((String, String) -> Void)?
    var onVoiceEdit: (() -> Void)?
    var voiceEditService: (() -> String?)?
    var onDictate: (() -> Void)?
    var onReplaceCurrentWord: ((String) -> Void)?
    var onSettingsChanged: ((FlowVoiceSettings) -> Void)?
    var onMenuChanged: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var documentContext: (() -> String?)?
    var drawerStatus: (() -> KeyboardDrawerStatus)?
    private(set) var isMenuVisible = false

    private var settings = FlowVoiceSettings.default
    private var theme = KeyboardTheme.dark
    private var isShifted = false
    private var capsLock = false
    private var lastShiftTap: Date?
    private var page: KeyboardPage = .letters
    private var deleteTimer: Timer?
    private var deleteHoldStarted: Date?
    private let checker = UITextChecker()

    private let menuButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let suggestionBar = KeyboardSuggestionBar()
    private let drawer = KeyboardQuickDrawer()
    private let notice = UIButton(type: .system)
    private var noticeAction: (() -> Void)?
    private var noticeTimer: Timer?
    private let keysStack = UIStackView()
    private weak var shiftKey: KeyboardKeyButton?
    private var letterButtons: [KeyboardKeyButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        configureHeader()
        configureKeys()
        configureDrawer()
        apply(theme: .dark)
        refreshSuggestions()
        refreshAutoShift()
        refreshLetterCase()
    }

    required init?(coder: NSCoder) { nil }

    func apply(settings: FlowVoiceSettings) {
        self.settings = settings
        refreshDrawer()
    }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = isMenuVisible ? theme.drawer : theme.background
        menuButton.tintColor = theme.text
        micButton.backgroundColor = theme.micFill
        micButton.tintColor = theme.micTint
        suggestionBar.apply(theme: theme)
        notice.backgroundColor = theme.background
        notice.setTitleColor(theme.text, for: .normal)
        rebuildKeys()
        refreshDrawer()
    }

    func refreshFromDocument() {
        refreshAutoShift()
        refreshLetterCase()
        refreshSuggestions()
    }

    // Extend taps into the gutters without moving the visible keycaps.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        guard target != nil, !(target is UIControl), !isMenuVisible, !keysStack.isHidden,
              keysStack.frame.contains(point) else { return target }
        for key in letterButtons {
            let frame = key.convert(key.bounds, to: self)
            if frame.insetBy(dx: -KeyboardMetrics.keySpacing / 2, dy: -KeyboardMetrics.rowSpacing / 2).contains(point) {
                return key
            }
        }
        return target
    }

    private func configureHeader() {
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        micButton.translatesAutoresizingMaskIntoConstraints = false
        suggestionBar.translatesAutoresizingMaskIntoConstraints = false

        menuButton.setImage(UIImage(systemName: "line.3.horizontal"), for: .normal)
        menuButton.accessibilityLabel = "Keyboard options"
        micButton.accessibilityLabel = "Dictate"
        micButton.layer.cornerRadius = 20
        menuButton.titleLabel?.font = .systemFont(ofSize: 26, weight: .medium)
        menuButton.addTarget(self, action: #selector(toggleMenu), for: .touchUpInside)

        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        micButton.setPreferredSymbolConfiguration(.init(pointSize: 19, weight: .medium), forImageIn: .normal)
        micButton.addTarget(self, action: #selector(dictate), for: .touchUpInside)

        suggestionBar.onSelect = { [weak self] suggestion in
            self?.applySuggestion(suggestion)
        }

        addSubview(menuButton)
        addSubview(suggestionBar)
        addSubview(micButton)
        // Covers the suggestions for a few seconds.
        notice.translatesAutoresizingMaskIntoConstraints = false
        notice.isHidden = true
        notice.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        notice.titleLabel?.adjustsFontSizeToFitWidth = true
        notice.titleLabel?.minimumScaleFactor = 0.7
        notice.addAction(UIAction { [weak self] _ in
            let action = self?.noticeAction
            self?.hideNotice()
            action?()
        }, for: .touchUpInside)
        addSubview(notice)
        NSLayoutConstraint.activate([
            menuButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            menuButton.topAnchor.constraint(equalTo: topAnchor, constant: 11),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 40),
            micButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            micButton.centerYAnchor.constraint(equalTo: menuButton.centerYAnchor),
            micButton.widthAnchor.constraint(equalToConstant: 40),
            micButton.heightAnchor.constraint(equalToConstant: 40),
            suggestionBar.leadingAnchor.constraint(equalTo: menuButton.trailingAnchor, constant: 4),
            suggestionBar.trailingAnchor.constraint(equalTo: micButton.leadingAnchor, constant: -8),
            suggestionBar.centerYAnchor.constraint(equalTo: menuButton.centerYAnchor),
            suggestionBar.heightAnchor.constraint(equalToConstant: 36),
            notice.leadingAnchor.constraint(equalTo: suggestionBar.leadingAnchor),
            notice.trailingAnchor.constraint(equalTo: suggestionBar.trailingAnchor),
            notice.topAnchor.constraint(equalTo: suggestionBar.topAnchor),
            notice.bottomAnchor.constraint(equalTo: suggestionBar.bottomAnchor)
        ])
    }

    private func configureDrawer() {
        drawer.translatesAutoresizingMaskIntoConstraints = false
        drawer.isHidden = true
        drawer.onClose = { [weak self] in self?.setMenuVisible(false) }
        drawer.selectedText = { [weak self] in self?.selectedText?() }
        drawer.onVoiceEdit = { [weak self] in self?.onVoiceEdit?() }
        drawer.voiceEditService = { [weak self] in self?.voiceEditService?() }
        drawer.replaceSelection = { [weak self] source, result in self?.replaceSelection?(source, result) }
        drawer.onMode = { [weak self] mode in
            guard let self else { return }
            self.settings.writingMode = mode
            self.onSettingsChanged?(self.settings)
            self.setMenuVisible(false)
        }
        drawer.onTone = { [weak self] tone in
            guard let self else { return }
            self.settings.defaultTone = tone
            self.onSettingsChanged?(self.settings)
            self.refreshDrawer()
        }
        drawer.onEngine = { [weak self] engine in
            guard let self else { return }
            self.settings.speechEngine = engine
            self.onSettingsChanged?(self.settings)
            self.refreshDrawer()
        }
        drawer.onSettings = { [weak self] in self?.onOpenSettings?() }
        addSubview(drawer)
        NSLayoutConstraint.activate([
            drawer.leadingAnchor.constraint(equalTo: leadingAnchor),
            drawer.trailingAnchor.constraint(equalTo: trailingAnchor),
            drawer.topAnchor.constraint(equalTo: topAnchor),
            drawer.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    private func configureKeys() {
        keysStack.axis = .vertical
        keysStack.spacing = KeyboardMetrics.rowSpacing
        keysStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keysStack)
        NSLayoutConstraint.activate([
            keysStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: KeyboardMetrics.sideInset),
            keysStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -KeyboardMetrics.sideInset),
            keysStack.topAnchor.constraint(equalTo: topAnchor, constant: KeyboardMetrics.headerHeight + 4),
            keysStack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -KeyboardMetrics.bottomPadding)
        ])
        rebuildKeys()
    }

    private func rebuildKeys() {
        keysStack.arrangedSubviews.forEach {
            keysStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        letterButtons.removeAll()
        switch page {
        case .letters:
            keysStack.addArrangedSubview(letterRow(["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"]))
            keysStack.addArrangedSubview(letterRow(["A", "S", "D", "F", "G", "H", "J", "K", "L"], inset: 18))
            keysStack.addArrangedSubview(shiftRow())
            keysStack.addArrangedSubview(bottomRow(toggleTitle: "123"))
        case .numbers:
            keysStack.addArrangedSubview(letterRow(["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"], letters: false))
            keysStack.addArrangedSubview(letterRow(["-", "/", ":", ";", "(", ")", "$", "&", "@", "\""], letters: false))
            keysStack.addArrangedSubview(symbolShiftRow([".", ",", "?", "!", "'"]))
            keysStack.addArrangedSubview(bottomRow(toggleTitle: "ABC"))
        case .symbols:
            keysStack.addArrangedSubview(letterRow(["[", "]", "{", "}", "#", "%", "^", "*", "+", "="], letters: false))
            keysStack.addArrangedSubview(letterRow(["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"], letters: false))
            keysStack.addArrangedSubview(symbolShiftRow([".", ",", "?", "!", "'"]))
            keysStack.addArrangedSubview(bottomRow(toggleTitle: "ABC"))
        }
        refreshLetterCase()
    }

    private func letterRow(_ titles: [String], inset: CGFloat = 0, letters: Bool = true) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KeyboardMetrics.keySpacing
        row.distribution = .fillEqually
        for title in titles {
            let button = makeKey(title: displayTitle(title, letters: letters), popup: true)
            button.addAction(UIAction { [weak self] _ in
                self?.insertKey(title, letters: letters)
            }, for: .touchUpInside)
            if letters { letterButtons.append(button) }
            row.addArrangedSubview(button)
        }
        row.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyHeight).isActive = true
        if inset == 0 { return row }
        let wrap = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -inset),
            row.topAnchor.constraint(equalTo: wrap.topAnchor),
            row.bottomAnchor.constraint(equalTo: wrap.bottomAnchor)
        ])
        return wrap
    }

    private func shiftRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KeyboardMetrics.keySpacing
        row.distribution = .fill
        let shift = makeKey(title: "", alt: true, popup: false)
        shiftKey = shift
        shift.setImage(UIImage(systemName: capsLock ? "capslock.fill" : (isShifted ? "shift.fill" : "shift")), for: .normal)
        shift.addTarget(self, action: #selector(shiftTapped), for: .touchUpInside)
        shift.widthAnchor.constraint(equalToConstant: 44).isActive = true
        row.addArrangedSubview(shift)

        let letters = UIStackView()
        letters.axis = .horizontal
        letters.spacing = KeyboardMetrics.keySpacing
        letters.distribution = .fillEqually
        for title in ["Z", "X", "C", "V", "B", "N", "M"] {
            let button = makeKey(title: displayTitle(title, letters: true), popup: true)
            button.addAction(UIAction { [weak self] _ in
                self?.insertKey(title, letters: true)
            }, for: .touchUpInside)
            letterButtons.append(button)
            letters.addArrangedSubview(button)
        }
        row.setCustomSpacing(13, after: shift)
        row.addArrangedSubview(letters)
        row.setCustomSpacing(13, after: letters)
        row.addArrangedSubview(makeDeleteKey())
        row.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyHeight).isActive = true
        return row
    }

    private func symbolShiftRow(_ titles: [String]) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KeyboardMetrics.keySpacing
        let more = makeKey(title: page == .numbers ? "#+=" : "123", alt: true, popup: false)
        more.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        more.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.page = self.page == .numbers ? .symbols : .numbers
            self.rebuildKeys()
        }, for: .touchUpInside)
        more.widthAnchor.constraint(equalToConstant: 52).isActive = true
        row.addArrangedSubview(more)
        let symbols = UIStackView()
        symbols.axis = .horizontal
        symbols.spacing = KeyboardMetrics.keySpacing
        symbols.distribution = .fillEqually
        for title in titles {
            let button = makeKey(title: title, popup: true)
            button.addAction(UIAction { [weak self] _ in
                self?.insertPlain(title)
            }, for: .touchUpInside)
            symbols.addArrangedSubview(button)
        }
        row.addArrangedSubview(symbols)
        row.addArrangedSubview(makeDeleteKey())
        row.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyHeight).isActive = true
        return row
    }

    private func bottomRow(toggleTitle: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = KeyboardMetrics.keySpacing
        let toggle = makeKey(title: toggleTitle, alt: true, popup: false)
        toggle.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.page = toggleTitle == "123" ? .numbers : .letters
            self.rebuildKeys()
        }, for: .touchUpInside)

        let space = makeKey(title: "FlowVoice", alt: false, popup: false)
        space.titleLabel?.font = .systemFont(ofSize: 16, weight: .regular)
        space.addAction(UIAction { [weak self] _ in
            self?.insertSpace()
        }, for: .touchUpInside)

        let ret = makeKey(title: "", alt: true, popup: false)
        ret.setImage(UIImage(systemName: "return"), for: .normal)
        ret.addAction(UIAction { [weak self] _ in
            self?.feedback()
            self?.onReturn?()
            self?.refreshFromDocument()
        }, for: .touchUpInside)

        row.addArrangedSubview(toggle)
        row.addArrangedSubview(space)
        row.addArrangedSubview(ret)
        // UIKit requires a shared view hierarchy before activating these constraints.
        NSLayoutConstraint.activate([
            toggle.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.237),
            ret.widthAnchor.constraint(equalTo: row.widthAnchor, multiplier: 0.237)
        ])
        row.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyHeight).isActive = true
        return row
    }

    private func makeDeleteKey() -> KeyboardKeyButton {
        let delete = makeKey(title: "", alt: true, popup: false)
        delete.setImage(UIImage(systemName: "delete.left"), for: .normal)
        delete.widthAnchor.constraint(equalToConstant: 44).isActive = true
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return delete
    }

    private func makeKey(title: String, alt: Bool = false, popup: Bool) -> KeyboardKeyButton {
        let button = KeyboardKeyButton()
        button.isAlt = alt
        button.popupEnabled = popup
        button.theme = theme
        button.setTitle(title, for: .normal)
        if alt {
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        }
        button.heightAnchor.constraint(equalToConstant: KeyboardMetrics.keyHeight).isActive = true
        return button
    }

    private func displayTitle(_ title: String, letters: Bool) -> String {
        guard letters else { return title }
        return (isShifted || capsLock) ? title.uppercased() : title.lowercased()
    }

    private func refreshLetterCase() {
        guard page == .letters else { return }
        let active = isShifted || capsLock
        shiftKey?.setImage(UIImage(systemName: capsLock ? "capslock.fill" : (active ? "shift.fill" : "shift")), for: .normal)
        shiftKey?.backgroundColor = active ? theme.keyAltPressed : theme.keyAlt
        let titles = ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P", "A", "S", "D", "F", "G", "H", "J", "K", "L", "Z", "X", "C", "V", "B", "N", "M"]
        for (button, title) in zip(letterButtons, titles) {
            button.setTitle(displayTitle(title, letters: true), for: .normal)
        }
    }

    private func insertKey(_ title: String, letters: Bool) {
        feedback()
        onInsert?(displayTitle(title, letters: letters))
        if letters, isShifted, !capsLock {
            isShifted = false
        }
        refreshFromDocument()
    }

    private func insertPlain(_ title: String) {
        feedback()
        onInsert?(title)
        refreshFromDocument()
    }

    private func insertSpace() {
        feedback()
        let before = documentContext?()
        if KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: before) {
            onDelete?()
            onInsert?(". ")
        } else {
            onInsert?(" ")
        }
        refreshFromDocument()
    }

    private func applySuggestion(_ suggestion: String) {
        guard !suggestion.isEmpty else { return }
        feedback()
        onReplaceCurrentWord?(suggestion)
        refreshFromDocument()
    }

    private func refreshSuggestions() {
        if AppGroupConstants.sharedDefaults.object(forKey: "keyboard.suggestions") as? Bool == false {
            suggestionBar.isHidden = true
            return
        }
        let before = documentContext?() ?? ""
        let word = KeyboardTypingHelpers.currentWord(before: before)
        var guesses: [String] = []
        if !word.isEmpty {
            let range = NSRange(location: 0, length: (word as NSString).length)
            guesses.append(contentsOf: checker.completions(forPartialWordRange: range, in: word, language: "en_US") ?? [])
            guesses.append(contentsOf: checker.guesses(forWordRange: range, in: word, language: "en_US") ?? [])
        } else {
            guesses = []
        }
        suggestionBar.isHidden = isMenuVisible || word.isEmpty
        suggestionBar.setSlots(KeyboardTypingHelpers.paddedSuggestions(guesses, currentWord: word))
    }

    private func refreshAutoShift() {
        guard !capsLock, page == .letters else { return }
        let shouldShift = KeyboardTypingHelpers.shouldAutoCapitalize(before: documentContext?())
        if shouldShift != isShifted {
            isShifted = shouldShift
        }
    }

    private func refreshDrawer() {
        let info = drawerStatus?() ?? KeyboardDrawerStatus(
            summary: settings.speechEngine == .elevenLabs
                ? "ElevenLabs · \(settings.elevenLabs.resolvedRealtimeModelID)"
                : "On-device Apple Speech",
            status: "Keyboard ready"
        )
        drawer.apply(settings: settings, theme: theme, status: info.status, engineSummary: info.summary)
    }

    private func setMenuVisible(_ visible: Bool) {
        if !visible { drawer.discardPreview() }
        isMenuVisible = visible
        drawer.isHidden = !visible
        keysStack.isHidden = visible
        menuButton.isHidden = visible
        suggestionBar.isHidden = visible
        if !visible { refreshSuggestions() }
        micButton.isHidden = visible
        backgroundColor = visible ? theme.drawer : theme.background
        if visible { refreshDrawer() }
        onMenuChanged?()
    }

    func showNotice(_ message: String, undo: @escaping () -> Void) {
        noticeAction = undo
        notice.setTitle(message + "  ·  Undo", for: .normal)
        notice.isHidden = false
        UIAccessibility.post(notification: .announcement, argument: message)
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in self?.hideNotice() }
    }

    private func hideNotice() {
        noticeTimer?.invalidate()
        noticeTimer = nil
        noticeAction = nil
        notice.isHidden = true
    }

    func showEditMessage(_ message: String) {
        drawer.show(message: message)
        if !isMenuVisible { setMenuVisible(true) } else { refreshDrawer() }
    }

    func showEdit(_ source: String, _ result: String, by service: String) {
        drawer.show(source: source, result: result, by: service)
        if !isMenuVisible { setMenuVisible(true) } else { refreshDrawer() }
    }

    private func feedback() {
        UIDevice.current.playInputClick()
    }


    @objc private func toggleMenu() { setMenuVisible(!isMenuVisible) }
    @objc private func dictate() { onDictate?() }

    @objc private func shiftTapped() {
        feedback()
        let now = Date()
        if let lastShiftTap, now.timeIntervalSince(lastShiftTap) < 0.35 {
            capsLock.toggle()
            isShifted = capsLock
        } else if capsLock {
            capsLock = false
            isShifted = false
        } else {
            isShifted.toggle()
        }
        lastShiftTap = now
        rebuildKeys()
    }

    @objc private func deleteDown() {
        feedback()
        onDelete?()
        refreshFromDocument()
        deleteHoldStarted = Date()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                guard let self else { return }
                let held = Date().timeIntervalSince(self.deleteHoldStarted ?? Date())
                if KeyboardTypingHelpers.shouldAccelerateWordDelete(holdDuration: held) {
                    self.onDeleteWord?()
                } else {
                    self.onDelete?()
                }
                self.refreshFromDocument()
            }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
        deleteHoldStarted = nil
    }
}

final class KeyboardSuggestionBar: UIView {
    var onSelect: ((String) -> Void)?
    private var buttons: [UIButton] = []
    private var dividers: [UIView] = []
    private var theme = KeyboardTheme.dark

    override init(frame: CGRect) {
        super.init(frame: frame)
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        for index in 0..<3 {
            if index > 0 {
                let divider = UIView()
                divider.translatesAutoresizingMaskIntoConstraints = false
                divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
                stack.addArrangedSubview(divider)
                dividers.append(divider)
            }
            let button = UIButton(type: .system)
            button.titleLabel?.font = .systemFont(ofSize: 16, weight: .regular)
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.7
            button.addAction(UIAction { [weak self] _ in
                guard let title = button.title(for: .normal), !title.isEmpty else { return }
                self?.onSelect?(title)
            }, for: .touchUpInside)
            stack.addArrangedSubview(button)
            buttons.append(button)
        }
        if buttons.count == 3 {
            buttons[1].widthAnchor.constraint(equalTo: buttons[0].widthAnchor).isActive = true
            buttons[2].widthAnchor.constraint(equalTo: buttons[0].widthAnchor).isActive = true
        }
    }

    required init?(coder: NSCoder) { nil }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        buttons.forEach { $0.setTitleColor(theme.text, for: .normal) }
        dividers.forEach { $0.backgroundColor = theme.divider }
    }

    func setSlots(_ slots: [String]) {
        for (index, button) in buttons.enumerated() {
            let title = index < slots.count ? slots[index] : ""
            button.setTitle(title, for: .normal)
            button.isEnabled = !title.isEmpty
        }
    }
}

final class KeyboardListeningView: UIView {
    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?
    var onOpenApp: (() -> Void)?
    var onRetry: (() -> Void)?

    private let cancelButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let waveform = DotWaveformView()
    private let statusLabel = UILabel()
    private let routeLabel = UILabel()
    private let previewLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    private let actionRow = UIStackView()
    private var statusTopToWaveform: NSLayoutConstraint?
    private var statusTopToChrome: NSLayoutConstraint?
    private var theme = KeyboardTheme.dark

    override init(frame: CGRect) {
        super.init(frame: frame)
        configure()
        apply(theme: .dark)
    }

    required init?(coder: NSCoder) { nil }

    func apply(theme: KeyboardTheme) {
        self.theme = theme
        backgroundColor = theme.background
        styleCircle(cancelButton, fill: theme.closeFill, icon: "xmark", tint: theme.text)
        styleCircle(doneButton, fill: theme.micFill, icon: "checkmark", tint: theme.micTint)
        statusLabel.textColor = theme.text
        routeLabel.textColor = theme.secondary
        previewLabel.textColor = theme.text
        waveform.dotColor = theme.isDark ? UIColor(red: 0.78, green: 0.72, blue: 1, alpha: 1) : .systemIndigo
        retryButton.backgroundColor = theme.closeFill
        retryButton.setTitleColor(theme.text, for: .normal)
    }

    func apply(snapshot: DictationSessionSnapshot) {
        waveform.level = CGFloat(snapshot.audioLevel)
        waveform.isAnimating = snapshot.phase == .recording
        actionRow.isHidden = true
        previewLabel.isHidden = true
        waveform.isHidden = false
        switch snapshot.phase {
        case .recording:
            statusLabel.text = "Listening"
            routeLabel.text = snapshot.inputRouteName.isEmpty ? "iPhone Microphone" : snapshot.inputRouteName
            if let preview = KeyboardTranscriptInsertion.livePreview(from: snapshot) {
                previewLabel.text = preview
                previewLabel.isHidden = false
            }
        case .processing:
            statusLabel.text = "Transcribing…"
            routeLabel.text = snapshot.inputRouteName.isEmpty ? "iPhone Microphone" : snapshot.inputRouteName
            waveform.isAnimating = true
            waveform.level = 0.35
            if let preview = KeyboardTranscriptInsertion.livePreview(from: snapshot) {
                previewLabel.text = preview
                previewLabel.isHidden = false
            }
        case .launching, .ready:
            statusLabel.text = "Opening FlowVoice"
            routeLabel.text = "Starting background audio…"
        case .failed:
            statusLabel.text = "Dictation needs attention"
            routeLabel.text = snapshot.errorMessage ?? "Open FlowVoice, then return to this keyboard."
            waveform.isHidden = true
            actionRow.isHidden = false
            statusTopToWaveform?.isActive = false
            statusTopToChrome?.isActive = true
            return
        default:
            statusLabel.text = "Listening"
            routeLabel.text = "iPhone Microphone"
        }
        statusTopToChrome?.isActive = false
        statusTopToWaveform?.isActive = true
    }

    private func configure() {
        [cancelButton, doneButton, waveform, statusLabel, routeLabel, previewLabel, actionRow].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        statusLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        routeLabel.font = .systemFont(ofSize: 14, weight: .regular)
        routeLabel.textAlignment = .center
        routeLabel.numberOfLines = 4
        previewLabel.font = .systemFont(ofSize: 15, weight: .medium)
        previewLabel.textAlignment = .center
        previewLabel.numberOfLines = 3
        previewLabel.isHidden = true

        actionButton.setTitle("Open FlowVoice", for: .normal)
        actionButton.setTitleColor(.black, for: .normal)
        actionButton.backgroundColor = .white
        actionButton.layer.cornerRadius = 16
        actionButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)

        retryButton.setTitle("Retry", for: .normal)
        retryButton.layer.cornerRadius = 16
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        actionRow.axis = .horizontal
        actionRow.spacing = 10
        actionRow.distribution = .fillEqually
        actionRow.addArrangedSubview(retryButton)
        actionRow.addArrangedSubview(actionButton)
        actionRow.isHidden = true

        NSLayoutConstraint.activate([
            cancelButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            cancelButton.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            cancelButton.widthAnchor.constraint(equalToConstant: 44),
            cancelButton.heightAnchor.constraint(equalToConstant: 44),
            doneButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            doneButton.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            doneButton.widthAnchor.constraint(equalToConstant: 44),
            doneButton.heightAnchor.constraint(equalToConstant: 44),
            waveform.centerXAnchor.constraint(equalTo: centerXAnchor),
            waveform.topAnchor.constraint(equalTo: cancelButton.bottomAnchor, constant: 28),
            waveform.widthAnchor.constraint(equalToConstant: 160),
            waveform.heightAnchor.constraint(equalToConstant: 28),
            statusLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            statusLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            routeLabel.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 4),
            routeLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            routeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            previewLabel.topAnchor.constraint(equalTo: routeLabel.bottomAnchor, constant: 8),
            previewLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            previewLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            actionRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            actionRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            actionRow.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            actionRow.heightAnchor.constraint(equalToConstant: 36),
            retryButton.heightAnchor.constraint(equalToConstant: 36),
            actionButton.heightAnchor.constraint(equalToConstant: 36),
            routeLabel.bottomAnchor.constraint(lessThanOrEqualTo: actionRow.topAnchor, constant: -10)
        ])
        let toWaveform = statusLabel.topAnchor.constraint(equalTo: waveform.bottomAnchor, constant: 16)
        let toChrome = statusLabel.topAnchor.constraint(equalTo: cancelButton.bottomAnchor, constant: 20)
        toWaveform.isActive = true
        statusTopToWaveform = toWaveform
        statusTopToChrome = toChrome
    }

    private func styleCircle(_ button: UIButton, fill: UIColor, icon: String, tint: UIColor) {
        button.backgroundColor = fill
        button.tintColor = tint
        button.setImage(UIImage(systemName: icon), for: .normal)
        button.layer.cornerRadius = 22
    }

    @objc private func cancelTapped() { onCancel?() }
    @objc private func doneTapped() { onFinish?() }
    @objc private func openTapped() { onOpenApp?() }
    @objc private func retryTapped() { onRetry?() }
}

final class DotWaveformView: UIView {
    var level: CGFloat = 0 {
        didSet { setNeedsLayout() }
    }
    var isAnimating = false {
        didSet { updateAnimation() }
    }
    var dotColor: UIColor = .white {
        didSet { dots.forEach { $0.backgroundColor = dotColor } }
    }

    private var dots: [UIView] = []
    private var displayLink: CADisplayLink?
    private var phase: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in 0..<17 {
            let dot = UIView()
            dot.backgroundColor = .white
            dot.layer.cornerRadius = 3
            addSubview(dot)
            dots.append(dot)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        let count = CGFloat(dots.count)
        let spacing: CGFloat = 5
        let total = count * 4 + (count - 1) * spacing
        var x = (bounds.width - total) / 2
        for (index, dot) in dots.enumerated() {
            let moving = isAnimating && !UIAccessibility.isReduceMotionEnabled
            let wave = moving ? abs(sin(phase + CGFloat(index) * 0.49)) : 0.45
            let envelope = 1 - abs(CGFloat(index) - 8) / 12
            let amplitude = moving ? min(1, max(0, level) * 2) : 0.25
            let height = 4 + envelope * amplitude * (9 + 15 * wave)
            dot.frame = CGRect(x: x, y: (bounds.height - height) / 2, width: 4, height: height)
            dot.layer.cornerRadius = 2
            x += 4 + spacing
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateAnimation()
    }

    private func updateAnimation() {
        if isAnimating && window != nil && !UIAccessibility.isReduceMotionEnabled {
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick))
                link.preferredFramesPerSecond = 30
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
        } else {
            displayLink?.invalidate()
            displayLink = nil
            setNeedsLayout()
        }
    }

    @objc private func tick() {
        phase += 0.18
        setNeedsLayout()
    }

    deinit {
        displayLink?.invalidate()
    }
}

private enum KeyboardPage {
    case letters
    case numbers
    case symbols
}
