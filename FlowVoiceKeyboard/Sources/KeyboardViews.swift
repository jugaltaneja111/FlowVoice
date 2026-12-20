import UIKit
import FlowVoiceCore

enum KeyboardPalette {
    static let background = UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1)
    static let key = UIColor(red: 0.27, green: 0.27, blue: 0.29, alpha: 1)
    static let keyAlt = UIColor(red: 0.20, green: 0.20, blue: 0.22, alpha: 1)
    static let menu = UIColor(red: 0.17, green: 0.17, blue: 0.18, alpha: 1)
    static let text = UIColor.white
    static let secondary = UIColor(white: 0.72, alpha: 1)
}

final class KeyboardIdleView: UIView {
    var onInsert: ((String) -> Void)?
    var onDelete: (() -> Void)?
    var onReturn: (() -> Void)?
    var onGlobe: (() -> Void)?
    var onDictate: (() -> Void)?
    var onUndo: (() -> Void)?
    var onSettingsChanged: ((FlowVoiceSettings) -> Void)?
    var onMenuChanged: (() -> Void)?
    var needsGlobe = true {
        didSet { globeButton.isHidden = !needsGlobe }
    }
    private(set) var isMenuVisible = false

    private var settings = FlowVoiceSettings.default
    private var isShifted = false
    private var capsLock = false
    private var lastShiftTap: Date?
    private var page: KeyboardPage = .letters
    private var deleteTimer: Timer?

    private let menuButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let menuPanel = KeyboardMenuPanel()
    private let keysStack = UIStackView()
    private let globeButton = UIButton(type: .system)
    private let languageList = UIScrollView()
    private let languageStack = UIStackView()
    private var letterButtons: [UIButton] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = KeyboardPalette.background
        configureHeader()
        configureKeys()
        configureMenu()
        configureGlobe()
    }

    required init?(coder: NSCoder) { nil }

    func apply(settings: FlowVoiceSettings) {
        self.settings = settings
        menuPanel.apply(settings: settings)
    }

    private func configureHeader() {
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        micButton.translatesAutoresizingMaskIntoConstraints = false
        menuButton.setTitle("≡", for: .normal)
        menuButton.titleLabel?.font = .systemFont(ofSize: 26, weight: .medium)
        menuButton.setTitleColor(.white, for: .normal)
        menuButton.addTarget(self, action: #selector(toggleMenu), for: .touchUpInside)

        micButton.backgroundColor = .white
        micButton.tintColor = .black
        micButton.setImage(UIImage(systemName: "mic.fill"), for: .normal)
        micButton.layer.cornerRadius = 22
        micButton.addTarget(self, action: #selector(dictate), for: .touchUpInside)

        addSubview(menuButton)
        addSubview(micButton)
        NSLayoutConstraint.activate([
            menuButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            menuButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            menuButton.widthAnchor.constraint(equalToConstant: 36),
            menuButton.heightAnchor.constraint(equalToConstant: 36),
            micButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            micButton.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            micButton.widthAnchor.constraint(equalToConstant: 44),
            micButton.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    private func configureMenu() {
        menuPanel.translatesAutoresizingMaskIntoConstraints = false
        menuPanel.isHidden = true
        menuPanel.onLanguage = { [weak self] in self?.showLanguageList() }
        menuPanel.onTone = { [weak self] tone in
            guard let self else { return }
            self.settings.defaultTone = tone
            self.onSettingsChanged?(self.settings)
            self.menuPanel.apply(settings: self.settings)
        }
        menuPanel.onQuiet = { [weak self] in
            guard let self else { return }
            self.settings.quietModeDefault.toggle()
            self.onSettingsChanged?(self.settings)
            self.menuPanel.apply(settings: self.settings)
        }
        menuPanel.onUndo = { [weak self] in self?.onUndo?() }
        addSubview(menuPanel)
        NSLayoutConstraint.activate([
            menuPanel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            menuPanel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            menuPanel.topAnchor.constraint(equalTo: menuButton.bottomAnchor, constant: 6)
        ])
    }

    private func configureKeys() {
        keysStack.axis = .vertical
        keysStack.spacing = 8
        keysStack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(keysStack)
        NSLayoutConstraint.activate([
            keysStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            keysStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            keysStack.topAnchor.constraint(equalTo: micButton.bottomAnchor, constant: 10),
            keysStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -36)
        ])
        rebuildKeys()
    }

    private func configureGlobe() {
        globeButton.translatesAutoresizingMaskIntoConstraints = false
        globeButton.setImage(UIImage(systemName: "globe"), for: .normal)
        globeButton.tintColor = .white
        globeButton.addTarget(self, action: #selector(globeTapped), for: .touchUpInside)
        addSubview(globeButton)
        NSLayoutConstraint.activate([
            globeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            globeButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            globeButton.widthAnchor.constraint(equalToConstant: 32),
            globeButton.heightAnchor.constraint(equalToConstant: 28)
        ])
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
            keysStack.addArrangedSubview(letterRow(["A", "S", "D", "F", "G", "H", "J", "K", "L"], inset: 16))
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
        row.spacing = 5
        row.distribution = .fillEqually
        for title in titles {
            let button = makeKey(title: displayTitle(title, letters: letters))
            button.addAction(UIAction { [weak self] _ in
                self?.insertKey(title, letters: letters)
            }, for: .touchUpInside)
            if letters { letterButtons.append(button) }
            row.addArrangedSubview(button)
        }
        if inset == 0 { return row }
        let wrap = UIView()
        row.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset),
            row.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -inset),
            row.topAnchor.constraint(equalTo: wrap.topAnchor),
            row.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            wrap.heightAnchor.constraint(equalToConstant: 42)
        ])
        return wrap
    }

    private func shiftRow() -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 5
        row.distribution = .fill
        let shift = makeKey(title: "", alt: true)
        shift.setImage(UIImage(systemName: capsLock ? "capslock.fill" : "shift.fill"), for: .normal)
        shift.tintColor = .white
        shift.addTarget(self, action: #selector(shiftTapped), for: .touchUpInside)
        shift.widthAnchor.constraint(equalToConstant: 44).isActive = true
        row.addArrangedSubview(shift)

        let letters = UIStackView()
        letters.axis = .horizontal
        letters.spacing = 5
        letters.distribution = .fillEqually
        for title in ["Z", "X", "C", "V", "B", "N", "M"] {
            let button = makeKey(title: displayTitle(title, letters: true))
            button.addAction(UIAction { [weak self] _ in
                self?.insertKey(title, letters: true)
            }, for: .touchUpInside)
            letterButtons.append(button)
            letters.addArrangedSubview(button)
        }
        row.addArrangedSubview(letters)
        row.addArrangedSubview(makeDeleteKey())
        row.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return row
    }

    private func symbolShiftRow(_ titles: [String]) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 5
        let more = makeKey(title: page == .numbers ? "#+=" : "123", alt: true)
        more.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.page = self.page == .numbers ? .symbols : .numbers
            self.rebuildKeys()
        }, for: .touchUpInside)
        more.widthAnchor.constraint(equalToConstant: 52).isActive = true
        row.addArrangedSubview(more)
        let symbols = UIStackView()
        symbols.axis = .horizontal
        symbols.spacing = 5
        symbols.distribution = .fillEqually
        for title in titles {
            let button = makeKey(title: title)
            button.addAction(UIAction { [weak self] _ in
                self?.onInsert?(title)
            }, for: .touchUpInside)
            symbols.addArrangedSubview(button)
        }
        row.addArrangedSubview(symbols)
        row.addArrangedSubview(makeDeleteKey())
        row.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return row
    }

    private func bottomRow(toggleTitle: String) -> UIView {
        let row = UIStackView()
        row.axis = .horizontal
        row.spacing = 5
        let toggle = makeKey(title: toggleTitle, alt: true)
        toggle.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            self.page = toggleTitle == "123" ? .numbers : .letters
            self.rebuildKeys()
        }, for: .touchUpInside)
        toggle.widthAnchor.constraint(equalToConstant: 52).isActive = true

        let space = makeKey(title: "FlowVoice", alt: true)
        space.addAction(UIAction { [weak self] _ in
            self?.onInsert?(" ")
        }, for: .touchUpInside)

        let ret = makeKey(title: "", alt: true)
        ret.setImage(UIImage(systemName: "return"), for: .normal)
        ret.tintColor = .white
        ret.addAction(UIAction { [weak self] _ in
            self?.onReturn?()
        }, for: .touchUpInside)
        ret.widthAnchor.constraint(equalToConstant: 72).isActive = true

        row.addArrangedSubview(toggle)
        row.addArrangedSubview(space)
        row.addArrangedSubview(ret)
        row.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return row
    }

    private func makeDeleteKey() -> UIButton {
        let delete = makeKey(title: "", alt: true)
        delete.setImage(UIImage(systemName: "delete.left"), for: .normal)
        delete.tintColor = .white
        delete.widthAnchor.constraint(equalToConstant: 44).isActive = true
        delete.addTarget(self, action: #selector(deleteDown), for: .touchDown)
        delete.addTarget(self, action: #selector(deleteUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return delete
    }

    private func makeKey(title: String, alt: Bool = false) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: alt ? 16 : 20, weight: .regular)
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.7
        button.titleLabel?.lineBreakMode = .byClipping
        button.backgroundColor = alt ? KeyboardPalette.keyAlt : KeyboardPalette.key
        button.layer.cornerRadius = 6
        button.heightAnchor.constraint(equalToConstant: 42).isActive = true
        return button
    }

    private func displayTitle(_ title: String, letters: Bool) -> String {
        guard letters else { return title }
        return (isShifted || capsLock) ? title.uppercased() : title.lowercased()
    }

    private func refreshLetterCase() {
        // Titles are applied at rebuild; rebuild after shift changes.
    }

    private func insertKey(_ title: String, letters: Bool) {
        let value = displayTitle(title, letters: letters)
        onInsert?(value)
        if letters, isShifted, !capsLock {
            isShifted = false
            rebuildKeys()
        }
    }

    @objc private func toggleMenu() {
        isMenuVisible.toggle()
        menuPanel.isHidden = !isMenuVisible
        languageList.isHidden = true
        keysStack.alpha = isMenuVisible ? 0.15 : 1
        keysStack.isUserInteractionEnabled = !isMenuVisible
        onMenuChanged?()
    }

    private func showLanguageList() {
        if languageList.superview == nil {
            languageList.translatesAutoresizingMaskIntoConstraints = false
            languageStack.axis = .vertical
            languageStack.spacing = 4
            languageStack.translatesAutoresizingMaskIntoConstraints = false
            languageList.addSubview(languageStack)
            addSubview(languageList)
            NSLayoutConstraint.activate([
                languageList.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
                languageList.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
                languageList.topAnchor.constraint(equalTo: menuButton.bottomAnchor, constant: 6),
                languageList.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
                languageStack.leadingAnchor.constraint(equalTo: languageList.contentLayoutGuide.leadingAnchor),
                languageStack.trailingAnchor.constraint(equalTo: languageList.contentLayoutGuide.trailingAnchor),
                languageStack.topAnchor.constraint(equalTo: languageList.contentLayoutGuide.topAnchor),
                languageStack.bottomAnchor.constraint(equalTo: languageList.contentLayoutGuide.bottomAnchor),
                languageStack.widthAnchor.constraint(equalTo: languageList.frameLayoutGuide.widthAnchor)
            ])
        }
        languageStack.arrangedSubviews.forEach {
            languageStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        for language in LanguageCatalog.all {
            let button = UIButton(type: .system)
            button.setTitle(language.name, for: .normal)
            button.setTitleColor(.white, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: language.code == settings.languageCode ? .semibold : .regular)
            button.titleLabel?.lineBreakMode = .byClipping
            button.contentHorizontalAlignment = .left
            button.backgroundColor = KeyboardPalette.keyAlt
            button.layer.cornerRadius = 8
            button.heightAnchor.constraint(equalToConstant: 34).isActive = true
            button.addAction(UIAction { [weak self] _ in
                guard let self else { return }
                self.settings.languageCode = language.code
                self.onSettingsChanged?(self.settings)
                self.languageList.isHidden = true
                self.menuPanel.isHidden = false
                self.menuPanel.apply(settings: self.settings)
            }, for: .touchUpInside)
            languageStack.addArrangedSubview(button)
        }
        menuPanel.isHidden = true
        languageList.isHidden = false
        languageList.backgroundColor = KeyboardPalette.menu
        languageList.layer.cornerRadius = 12
    }

    @objc private func dictate() { onDictate?() }
    @objc private func globeTapped() { onGlobe?() }

    @objc private func shiftTapped() {
        let now = Date()
        if let lastShiftTap, now.timeIntervalSince(lastShiftTap) < 0.35 {
            capsLock.toggle()
            isShifted = capsLock
        } else {
            if capsLock {
                capsLock = false
                isShifted = false
            } else {
                isShifted.toggle()
            }
        }
        lastShiftTap = now
        rebuildKeys()
    }

    @objc private func deleteDown() {
        onDelete?()
        deleteTimer?.invalidate()
        deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            self?.deleteTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
                self?.onDelete?()
            }
        }
    }

    @objc private func deleteUp() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

}

final class KeyboardMenuPanel: UIView {
    var onLanguage: (() -> Void)?
    var onTone: ((ToneStyle) -> Void)?
    var onQuiet: (() -> Void)?
    var onUndo: (() -> Void)?

    private let languageButton = UIButton(type: .system)
    private let toneControl = UISegmentedControl(items: ToneStyle.allCases.map(\.displayName))
    private let quietButton = UIButton(type: .system)
    private let undoButton = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = KeyboardPalette.menu
        layer.cornerRadius = 12
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        configureRow(languageButton, title: "Language")
        languageButton.addTarget(self, action: #selector(languageTapped), for: .touchUpInside)
        toneControl.selectedSegmentTintColor = KeyboardPalette.key
        toneControl.setTitleTextAttributes([.foregroundColor: UIColor.white, .font: UIFont.systemFont(ofSize: 12, weight: .medium)], for: .normal)
        toneControl.addTarget(self, action: #selector(toneChanged), for: .valueChanged)
        configureRow(quietButton, title: "Quiet Mode")
        quietButton.addTarget(self, action: #selector(quietTapped), for: .touchUpInside)
        configureRow(undoButton, title: "Undo")
        undoButton.addTarget(self, action: #selector(undoTapped), for: .touchUpInside)

        [languageButton, toneControl, quietButton, undoButton].forEach { stack.addArrangedSubview($0) }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
            languageButton.heightAnchor.constraint(equalToConstant: 32),
            quietButton.heightAnchor.constraint(equalToConstant: 32),
            undoButton.heightAnchor.constraint(equalToConstant: 32)
        ])
    }

    required init?(coder: NSCoder) { nil }

    func apply(settings: FlowVoiceSettings) {
        let language = LanguageCatalog.language(for: settings.languageCode)
        languageButton.setTitle("Language  ·  \(language.name)", for: .normal)
        if let index = ToneStyle.allCases.firstIndex(of: settings.defaultTone) {
            toneControl.selectedSegmentIndex = index
        }
        quietButton.setTitle(settings.quietModeDefault ? "Quiet Mode  ·  On" : "Quiet Mode  ·  Off", for: .normal)
        undoButton.setTitle("Undo last dictation", for: .normal)
    }

    private func configureRow(_ button: UIButton, title: String) {
        button.setTitle(title, for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        button.titleLabel?.lineBreakMode = .byClipping
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.contentHorizontalAlignment = .left
        button.backgroundColor = KeyboardPalette.keyAlt
        button.layer.cornerRadius = 8
        button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
    }

    @objc private func languageTapped() { onLanguage?() }
    @objc private func quietTapped() { onQuiet?() }
    @objc private func undoTapped() { onUndo?() }
    @objc private func toneChanged() {
        let index = toneControl.selectedSegmentIndex
        guard ToneStyle.allCases.indices.contains(index) else { return }
        onTone?(ToneStyle.allCases[index])
    }
}

final class KeyboardListeningView: UIView {
    var onCancel: (() -> Void)?
    var onFinish: (() -> Void)?
    var onGlobe: (() -> Void)?
    var onOpenApp: (() -> Void)?
    var onRetry: (() -> Void)?
    var needsGlobe = true {
        didSet { globeButton.isHidden = !needsGlobe }
    }

    private let cancelButton = UIButton(type: .system)
    private let doneButton = UIButton(type: .system)
    private let waveform = DotWaveformView()
    private let statusLabel = UILabel()
    private let routeLabel = UILabel()
    private let previewLabel = UILabel()
    private let actionButton = UIButton(type: .system)
    private let retryButton = UIButton(type: .system)
    private let globeButton = UIButton(type: .system)
    private let actionRow = UIStackView()
    private var statusTopToWaveform: NSLayoutConstraint?
    private var statusTopToChrome: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = KeyboardPalette.background
        configure()
    }

    required init?(coder: NSCoder) { nil }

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
            statusLabel.text = "Cleaning up..."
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
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        doneButton.translatesAutoresizingMaskIntoConstraints = false
        waveform.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        routeLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        actionButton.translatesAutoresizingMaskIntoConstraints = false
        retryButton.translatesAutoresizingMaskIntoConstraints = false
        globeButton.translatesAutoresizingMaskIntoConstraints = false
        actionRow.translatesAutoresizingMaskIntoConstraints = false

        styleCircle(cancelButton, fill: UIColor(white: 0.28, alpha: 1), icon: "xmark", tint: .white)
        styleCircle(doneButton, fill: .white, icon: "checkmark", tint: .black)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        doneButton.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)

        statusLabel.font = .systemFont(ofSize: 20, weight: .semibold)
        statusLabel.textColor = .white
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 2
        routeLabel.font = .systemFont(ofSize: 14, weight: .regular)
        routeLabel.textColor = KeyboardPalette.secondary
        routeLabel.textAlignment = .center
        routeLabel.numberOfLines = 4
        routeLabel.adjustsFontSizeToFitWidth = true
        routeLabel.minimumScaleFactor = 0.85

        previewLabel.font = .systemFont(ofSize: 15, weight: .medium)
        previewLabel.textColor = .white
        previewLabel.textAlignment = .center
        previewLabel.numberOfLines = 2
        previewLabel.isHidden = true

        actionButton.setTitle("Open FlowVoice", for: .normal)
        actionButton.setTitleColor(.black, for: .normal)
        actionButton.backgroundColor = .white
        actionButton.layer.cornerRadius = 16
        actionButton.addTarget(self, action: #selector(openTapped), for: .touchUpInside)

        retryButton.setTitle("Retry", for: .normal)
        retryButton.setTitleColor(.white, for: .normal)
        retryButton.backgroundColor = UIColor(white: 0.28, alpha: 1)
        retryButton.layer.cornerRadius = 16
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        actionRow.axis = .horizontal
        actionRow.spacing = 10
        actionRow.distribution = .fillEqually
        actionRow.addArrangedSubview(retryButton)
        actionRow.addArrangedSubview(actionButton)
        actionRow.isHidden = true

        globeButton.setImage(UIImage(systemName: "globe"), for: .normal)
        globeButton.tintColor = .white
        globeButton.addTarget(self, action: #selector(globeTapped), for: .touchUpInside)

        [cancelButton, doneButton, waveform, statusLabel, routeLabel, previewLabel, actionRow, globeButton].forEach(addSubview)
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
            globeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            globeButton.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            globeButton.widthAnchor.constraint(equalToConstant: 32),
            globeButton.heightAnchor.constraint(equalToConstant: 28),
            actionRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 24),
            actionRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24),
            actionRow.bottomAnchor.constraint(equalTo: globeButton.topAnchor, constant: -10),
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
    @objc private func globeTapped() { onGlobe?() }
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

    private var dots: [UIView] = []
    private var displayLink: CADisplayLink?
    private var phase: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        for _ in 0..<10 {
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
        let spacing: CGFloat = 8
        let total = count * 6 + (count - 1) * spacing
        var x = (bounds.width - total) / 2
        for (index, dot) in dots.enumerated() {
            let wave = isAnimating ? (0.35 + 0.65 * abs(sin(phase + CGFloat(index) * 0.45))) : 0.35
            let amplitude = max(0.25, min(1, level == 0 ? wave : (0.3 + level * wave)))
            let size = 4 + amplitude * 6
            dot.frame = CGRect(x: x, y: (bounds.height - size) / 2, width: size, height: size)
            dot.layer.cornerRadius = size / 2
            x += 6 + spacing
        }
    }

    private func updateAnimation() {
        if isAnimating {
            if displayLink == nil {
                let link = CADisplayLink(target: self, selector: #selector(tick))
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
