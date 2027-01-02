import UIKit
import FlowVoiceCore

enum KeyboardDevice {
    /// FlowVoice is an iPhone app, so on an iPad iOS may describe the device as a phone. The hardware name does not.
    static let isTablet: Bool = {
        if UIDevice.current.userInterfaceIdiom == .pad || UIDevice.current.model.hasPrefix("iPad") { return true }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }.hasPrefix("iPad")
    }()
    /// The app may not know the microphone's name, and then calls it the iPhone's.
    static func microphone(_ name: String = "") -> String {
        name.isEmpty || name == "iPhone Microphone" ? (isTablet ? "iPad Microphone" : "iPhone Microphone") : name
    }
}

struct KeyboardDrawerStatus {
    var summary: String
    var status: String
}

/// What the text field asks the keyboard for.
struct KeyboardFieldTraits: Equatable {
    var type = UIKeyboardType.default
    var returnKey = UIReturnKeyType.default
    var capitals = UITextAutocapitalizationType.sentences
    var corrects = true

    init() {}
    init(_ proxy: UITextDocumentProxy) {
        type = proxy.keyboardType ?? .default
        returnKey = proxy.returnKeyType ?? .default
        capitals = proxy.autocapitalizationType ?? .sentences
        corrects = proxy.autocorrectionType != .no && ![.emailAddress, .URL, .webSearch, .asciiCapable, .numberPad, .decimalPad, .asciiCapableNumberPad].contains(type)
    }

    var field: KeyboardField {
        switch type {
        case .emailAddress, .twitter: return .email
        case .URL: return .url
        case .webSearch: return .search
        case .numberPad, .asciiCapableNumberPad: return .digits(separator: nil)
        case .decimalPad: return .digits(separator: Locale.current.decimalSeparator ?? ".")
        default: return .text
        }
    }
    /// Addresses hold no emoji, and there the space is better used for @ and the dot.
    var emoji: Bool { ![.emailAddress, .URL, .asciiCapable].contains(type) }
    var firstPage: KeyboardPage {
        switch type {
        case .numberPad, .decimalPad, .asciiCapableNumberPad: return .digits
        case .numbersAndPunctuation: return .numbers
        default: return .letters
        }
    }
    /// The symbol, its spoken name and whether the key is blue.
    var returnLook: (String, String, Bool) {
        switch returnKey {
        case .go: return ("arrow.right", "go", true)
        case .join: return ("arrow.right", "join", true)
        case .route: return ("arrow.right", "route", true)
        case .search, .google, .yahoo: return ("magnifyingglass", "search", true)
        case .send: return ("arrow.up", "send", true)
        case .done: return ("checkmark", "done", true)
        case .next: return ("chevron.right", "next", false)
        case .continue: return ("chevron.right", "continue", false)
        default: return ("return.left", "return", false)
        }
    }
}

final class KeyboardIdleView: UIView {
    var document: (() -> UITextDocumentProxy?)?
    var selectedText: (() -> String?)?
    var replaceSelection: ((String, String) -> Void)?
    var onVoiceEdit: (() -> Void)?
    var onAction: ((VoiceEdit.Action) -> Void)?
    var voiceEditService: (() -> String?)?
    /// Types the last dictation again. Nil when there is none to type.
    var lastDictation: (() -> (() -> Void)?)?
    var onDictate: (() -> Void)?
    var onSettingsChanged: ((FlowVoiceSettings) -> Void)?
    var onMenuChanged: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onDismiss: (() -> Void)?
    var drawerStatus: (() -> KeyboardDrawerStatus)?
    private(set) var isMenuVisible = false
    let pad = KeyboardPadView()
    private(set) var emojiPanel: KeyboardEmojiPanel?
    /// The emoji search adds a row of results above the letters.
    var extraHeight: CGFloat { isSearchingEmoji ? max(0, KeyboardEmojiPanel.searchHeight - sizes.header) : 0 }
    private var isSearchingEmoji: Bool { emojiPanel?.isSearching == true }

    private var settings = FlowVoiceSettings.default
    private var theme = KeyboardTheme.dark
    private var traits = KeyboardFieldTraits()
    private var globe = false
    private(set) var sizes = KeyboardSizes.fitting(width: 393, landscape: false)

    private let menuButton = UIButton(type: .system)
    private let micButton = UIButton(type: .system)
    private let suggestionBar = KeyboardSuggestionBar()
    private let drawer = KeyboardQuickDrawer()
    private let notice = UIButton(type: .system)
    private var noticeAction: (() -> Void)?
    private var noticeTimer: Timer?
    /// The notice offers to undo or put back a dictation, until something else is typed.
    private var offersUndo = false
    private var undoTimer: Timer?
    /// Called just before dictated text is taken out again.
    var onUndo: (() -> Void)?
    /// A key changed the text.
    var onType: (() -> Void)?

    // Typing
    private let checker = UITextChecker()
    private let impact = UIImpactFeedbackGenerator(style: .light)
    private let selection = UISelectionFeedbackGenerator()
    private var deleteTimer: Timer?
    private var deletes = 0
    private var cursor: TrackpadCursorModel?
    private var suggestionsDue = false
    /// The person's own words, and shortcuts from iOS Settings.
    private var mine: Set<String> = []
    private var shortcuts: [String: String] = [:]
    /// The same words as the person writes them, for swiping.
    private var own: [String] = []
    /// The word just swiped, and the others it could have been.
    private var swiped: (text: String, others: [String])?
    /// Words the person has put back after a correction.
    private var kept: Set<String> = []
    private var corrected: (typed: String, text: String)?
    /// A suggestion added this space, so punctuation or another space replaces it.
    private var addedSpace = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        pad.translatesAutoresizingMaskIntoConstraints = true
        addSubview(pad)
        configureHeader()
        configureDrawer()
        // Enlarged letters of the top row reach over the header.
        bringSubviewToFront(pad)
        bringSubviewToFront(drawer)
        pad.onEffect = { [weak self] in self?.handle($0) }
        apply(theme: .dark)
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Appearance
    func apply(settings: FlowVoiceSettings) {
        guard settings != self.settings else { return }
        self.settings = settings
        refreshDrawer()
    }

    func apply(theme: KeyboardTheme) {
        guard theme != self.theme || backgroundColor == nil else { return }
        self.theme = theme
        backgroundColor = theme.background
        menuButton.tintColor = theme.text
        micButton.backgroundColor = theme.micFill
        micButton.tintColor = theme.micTint
        suggestionBar.apply(theme: theme)
        notice.setTitleColor(theme.text, for: .normal)
        pad.apply(theme: theme)
        emojiPanel?.apply(theme: theme)
        refreshDrawer()
    }

    func apply(traits: KeyboardFieldTraits, globe: Bool) {
        let changed = traits != self.traits
        guard changed || globe != self.globe else { return }
        if traits.firstPage != self.traits.firstPage || traits.type != self.traits.type { pad.show(traits.firstPage) }
        self.traits = traits
        self.globe = globe
        updateSwipes()
        applySetup()
    }

    /// The keyboard has come up again.
    func start() {
        closeEmoji()
        pad.show(traits.firstPage)
        corrected = nil
        swiped = nil
        addedSpace = false
        updateSwipes()
        // Read the words before the first swipe needs them.
        if pad.swipes { DispatchQueue.global(qos: .userInitiated).async { _ = SwipeDecoder.shared } }
        if hapticsOn { impact.prepare() }
        refreshFromDocument()
    }

    func stop() {
        endUndo()
        closeEmoji()
        pad.releaseAll()
        endDelete()
    }

    func learn(words: [String], shortcuts: [String: String]) {
        mine = Set(words.flatMap { $0.split(whereSeparator: \.isWhitespace) }.map { $0.lowercased() })
        self.shortcuts = shortcuts
        own = Array(Set(words.filter { shortcuts[$0.lowercased()] == nil && $0.count > 1 && !$0.contains(where: \.isWhitespace) })).sorted()
    }

    /// Addresses are not words, and the emoji search takes letters one at a time.
    private func updateSwipes() {
        pad.swipes = Self.option("swipe") && ![.emailAddress, .URL].contains(traits.type) && !isSearchingEmoji && !UIAccessibility.isVoiceOverRunning
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        sizes = .fitting(width: bounds.width, tablet: KeyboardDevice.isTablet)
        emojiPanel?.frame = CGRect(x: 0, y: 0, width: bounds.width, height: isSearchingEmoji ? KeyboardEmojiPanel.searchHeight : sizes.total)
        pad.frame = CGRect(x: 0, y: sizes.header + extraHeight, width: bounds.width, height: sizes.keysHeight + sizes.bottom)
        applySetup()
    }

    private func applySetup() {
        guard bounds.width > 0 else { return }
        let look = traits.returnLook
        let symbol = Locale.current.currencySymbol ?? "$"
        pad.apply(setup: .init(width: bounds.width, sizes: sizes, field: traits.field, globe: globe, emoji: traits.emoji,
                               currency: symbol.count == 1 ? symbol : "$",
                               returnSymbol: look.0, returnLabel: look.1, returnIsBlue: look.2))
    }

    // Touches between the header's buttons and the first row belong to the row.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let target = super.hitTest(point, with: event)
        if target === self, !pad.isHidden, point.y > pad.frame.minY - 8 { return pad }
        return target
    }

    private func configureHeader() {
        menuButton.translatesAutoresizingMaskIntoConstraints = false
        micButton.translatesAutoresizingMaskIntoConstraints = false
        suggestionBar.translatesAutoresizingMaskIntoConstraints = false

        menuButton.setImage(UIImage(systemName: "line.3.horizontal", withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .regular)), for: .normal)
        menuButton.accessibilityLabel = "Keyboard options"
        micButton.accessibilityLabel = "Dictate"
        micButton.layer.cornerRadius = 20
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
            menuButton.topAnchor.constraint(equalTo: topAnchor, constant: 7),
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
        drawer.onAction = { [weak self] in self?.onAction?($0) }
        drawer.voiceEditService = { [weak self] in self?.voiceEditService?() }
        drawer.lastDictation = { [weak self] in
            guard let insert = self?.lastDictation?() else { return nil }
            return { self?.setMenuVisible(false); insert() }
        }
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

    // MARK: Typing
    private static func option(_ name: String) -> Bool { AppGroupConstants.sharedDefaults.object(forKey: "keyboard." + name) as? Bool ?? true }
    // Off unless chosen, as on Apple's keyboard.
    private var hapticsOn: Bool { AppGroupConstants.sharedDefaults.bool(forKey: "keyboard.haptics") }

    private func handle(_ effect: KeyEffect) {
        switch effect {
        case .press, .tick: break
        default:
            endUndo()
            onType?()
        }
        if isSearchingEmoji, let panel = emojiPanel {
            switch effect {
            case .insert(let text): panel.type(text); pad.suggestCapital(false); return
            case .swipe: return
            case .space: panel.type(" "); return
            case .enter, .emoji: setEmojiSearch(false); return
            case .trackpad, .move: return
            default: break
            }
        }
        switch effect {
        case .press:
            UIDevice.current.playInputClick()
            if hapticsOn { impact.impactOccurred(intensity: 0.5); impact.prepare() }
        case .tick:
            if hapticsOn { selection.selectionChanged() }
        case .insert(let text): insert(text)
        case .swipe(let points, let shift, let letter): swipe(points, shift, letter)
        case .space: insertSpace()
        case .enter:
            finishWord()
            addedSpace = false
            document?()?.insertText("\n")
            corrected = nil
            swiped = nil
            refreshFromDocument()
        case .delete: beginDelete()
        case .deleteEnded: endDelete()
        case .trackpad(let on):
            let proxy = document?()
            cursor = on ? TrackpadCursorModel(before: proxy?.documentContextBeforeInput ?? "", after: proxy?.documentContextAfterInput ?? "", wrapWidth: 36) : nil
            corrected = nil
            swiped = nil
            addedSpace = false
            if !on { refreshFromDocument() }
        case .move(let steps, let lines):
            // Followed here, because the app reports the new position late.
            guard let offset = cursor?.move(steps: steps, lines: lines), offset != 0 else { return }
            document?()?.adjustTextPosition(byCharacterOffset: offset)
            if hapticsOn { selection.selectionChanged() }
        case .dismiss: onDismiss?()
        case .emoji: openEmoji()
        case .hold: break
        }
    }

    // MARK: Emoji
    private func openEmoji() {
        guard emojiPanel == nil else { return }
        hideNotice()
        let panel = KeyboardEmojiPanel()
        panel.apply(theme: theme)
        panel.onPick = { [weak self] emoji in
            guard let self else { return }
            self.handle(.press)
            self.corrected = nil
            self.swiped = nil
            self.addedSpace = false
            self.document?()?.insertText(emoji)
        }
        panel.onDelete = { [weak self] down in self?.handle(down ? .press : .deleteEnded); if down { self?.handle(.delete(held: true)) } }
        panel.onLetters = { [weak self] in self?.handle(.press); self?.closeEmoji() }
        panel.onSearch = { [weak self] on in self?.setEmojiSearch(on) }
        emojiPanel = panel
        insertSubview(panel, belowSubview: pad)
        showEmoji()
    }

    private func closeEmoji() {
        guard let panel = emojiPanel else { return }
        endDelete()
        emojiPanel = nil
        updateSwipes()
        panel.close()
        panel.removeFromSuperview()
        showEmoji()
        refreshFromDocument()
    }

    private func setEmojiSearch(_ on: Bool) {
        endDelete()
        emojiPanel?.setSearching(on)
        updateSwipes()
        if on { pad.show(.letters); pad.suggestCapital(false) }
        showEmoji()
    }

    private func showEmoji() {
        let open = emojiPanel != nil
        pad.isHidden = open && !isSearchingEmoji || isMenuVisible
        menuButton.isHidden = open || isMenuVisible
        micButton.isHidden = open || isMenuVisible
        refreshSuggestions()
        setNeedsLayout()
        // The keyboard is taller while searching.
        onMenuChanged?()
    }

    private var before: String { document?()?.documentContextBeforeInput ?? "" }
    private static let closers: Set<String> = [".", ",", "?", "!", ";", ":", ")"]

    private func insert(_ text: String) {
        guard let proxy = document?() else { return }
        if Self.closers.contains(text) {
            if addedSpace, before.hasSuffix(" ") { proxy.deleteBackward() } else { finishWord() }
        } else {
            corrected = nil
            // A letter after a swiped word starts the next word.
            if text.first?.isLetter == true, justSwiped != nil { proxy.insertText(" ") }
        }
        swiped = nil
        addedSpace = false
        proxy.insertText(text)
        if Self.closers.contains(text) { corrected?.text += text }
        refreshFromDocument()
    }

    /// The swiped word, while it still ends at the cursor.
    private var justSwiped: (text: String, others: [String])? {
        guard let swiped, before.hasSuffix(swiped.text) else { return nil }
        return swiped
    }

    private func swipe(_ points: [CGPoint], _ shift: ShiftState, _ letter: String?) {
        guard let proxy = document?() else { return }
        var words = pad.swipeKeys.map { SwipeDecoder.shared.words(for: points, on: $0, mine: own) } ?? []
        // Names the word list has in small letters, such as India.
        words = words.map { word in
            guard word == word.lowercased(), let name = guesses(word).first, name != word, name.lowercased() == word else { return word }
            return name
        }
        if shift == .on { words = words.map { $0.prefix(1).uppercased() + $0.dropFirst() } }
        if shift == .locked { words = words.map { $0.uppercased() } }
        guard let word = words.first else {
            if let letter { insert(letter) } else { refreshFromDocument() }
            return
        }
        if justSwiped == nil, !addedSpace { finishWord() }
        // The space between words is added here, so words can be swiped one after another.
        if let last = before.last, !last.isWhitespace, !"([{“‘\"'@#/-_".contains(last) || justSwiped != nil { proxy.insertText(" ") }
        proxy.insertText(word)
        swiped = (word, words)
        corrected = nil
        addedSpace = false
        if hapticsOn { selection.selectionChanged() }
        UIAccessibility.post(notification: .announcement, argument: word)
        refreshFromDocument()
    }

    private func insertSpace() {
        guard let proxy = document?() else { return }
        if addedSpace, before.hasSuffix(" ") { addedSpace = false; return }
        addedSpace = false
        if KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: before) {
            corrected = nil
            proxy.deleteBackward()
            proxy.insertText(". ")
        } else {
            finishWord()
            proxy.insertText(" ")
            corrected?.text += " "
        }
        swiped = nil
        refreshFromDocument()
    }

    /// Corrects the word before the cursor, if it is clearly mistyped.
    private func finishWord() {
        corrected = nil
        // Swiped words come from the word list, so they are not corrected.
        guard justSwiped == nil else { return }
        let context = before
        let word = KeyboardTypingHelpers.currentWord(before: context)
        guard !word.isEmpty, document?()?.selectedText?.isEmpty != false, let better = correction(word, context) else { return }
        replace(word, with: better)
        corrected = (word, better)
        UIAccessibility.post(notification: .announcement, argument: better)
    }

    private func correction(_ word: String, _ context: String) -> String? {
        guard traits.corrects, Self.option("autocorrect"), !kept.contains(word.lowercased()) else { return nil }
        // Part of an address, a tag or a file name.
        if let previous = context.dropLast(word.count).last, "@#/.:_-\\".contains(previous) { return nil }
        if let shortcut = shortcuts[word.lowercased()] { return shortcut == word ? nil : shortcut }
        return Autocorrect.correction(for: word, guesses: guesses(word), mine: mine)
    }

    private func guesses(_ word: String) -> [String] {
        let range = NSRange(location: 0, length: (word as NSString).length)
        guard checker.rangeOfMisspelledWord(in: word, range: range, startingAt: 0, wrap: false, language: "en_US").location != NSNotFound else { return [] }
        return checker.guesses(forWordRange: range, in: word, language: "en_US") ?? []
    }

    private func replace(_ word: String, with text: String) {
        guard let proxy = document?() else { return }
        for _ in 0..<word.count { proxy.deleteBackward() }
        proxy.insertText(text)
    }

    private func applySuggestion(_ suggestion: String) {
        handle(.press)
        let word = KeyboardTypingHelpers.currentWord(before: before)
        if suggestion == word { kept.insert(word.lowercased()) }
        if !word.isEmpty, suggestion != word { replace(word, with: suggestion) }
        document?()?.insertText(" ")
        corrected = nil
        swiped = nil
        addedSpace = true
        refreshFromDocument()
    }

    // MARK: Delete
    private func beginDelete() {
        deletes = 0
        deleteOnce()
        deleteTimer?.invalidate()
        schedule(after: 0.4)
    }
    private func schedule(after delay: TimeInterval) {
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.deleteOnce()
            self.schedule(after: self.deletes > 20 ? 0.18 : 0.09)
        }
        RunLoop.main.add(timer, forMode: .common)
        deleteTimer = timer
    }
    private func deleteOnce() {
        if isSearchingEmoji { deletes += 1; emojiPanel?.deleteTyped(); return }
        guard let proxy = document?() else { return }
        addedSpace = false
        deletes += 1
        if let last = corrected, deletes == 1, before.hasSuffix(last.text) {
            // Puts back what was typed, and leaves that word alone from now on.
            for _ in 0..<last.text.count { proxy.deleteBackward() }
            proxy.insertText(last.typed)
            kept.insert(last.typed.lowercased())
        } else if deletes == 1, let word = justSwiped?.text {
            // One swipe, one delete.
            for _ in 0..<word.count { proxy.deleteBackward() }
        } else {
            let count = deletes > 20 ? KeyboardTypingHelpers.wordDeleteCount(before: before) : 1
            for _ in 0..<count { proxy.deleteBackward() }
        }
        corrected = nil
        swiped = nil
        if deletes > 1, hapticsOn { selection.selectionChanged() }
        refreshFromDocument()
    }
    private func endDelete() {
        deleteTimer?.invalidate()
        deleteTimer = nil
    }

    // MARK: Following the text
    func refreshFromDocument() {
        guard !isSearchingEmoji else { return }
        pad.suggestCapital(wantsCapital())
        guard !suggestionsDue else { return }
        // After the letter has appeared, so that spelling never slows typing.
        suggestionsDue = true
        DispatchQueue.main.async { [weak self] in
            self?.suggestionsDue = false
            self?.refreshSuggestions()
        }
    }

    private func wantsCapital() -> Bool {
        switch traits.capitals {
        case .none: return false
        case .allCharacters: return true
        case .words: return before.last.map { $0.isWhitespace } ?? true
        default: return KeyboardTypingHelpers.shouldAutoCapitalize(before: before)
        }
    }

    private func refreshSuggestions() {
        let context = before
        let word = KeyboardTypingHelpers.currentWord(before: context)
        let shown = Self.option("suggestions") && !isMenuVisible && emojiPanel == nil && noticeAction == nil && !word.isEmpty && word.count < 30 && traits.firstPage != .digits
        suggestionBar.isHidden = !shown
        guard shown else { return }
        if let swiped = justSwiped {
            suggestionBar.setSlots(KeyboardTypingHelpers.paddedSuggestions(swiped.others, currentWord: swiped.text), highlighted: swiped.text)
            return
        }
        let range = NSRange(location: 0, length: (word as NSString).length)
        var others = checker.completions(forPartialWordRange: range, in: word, language: "en_US") ?? []
        let better = correction(word, context)
        if let better { others.insert(better, at: 0) } else { others += guesses(word) }
        suggestionBar.setSlots(KeyboardTypingHelpers.paddedSuggestions(others, currentWord: word), highlighted: better)
    }

    private func refreshDrawer() {
        guard isMenuVisible else { return }
        let info = drawerStatus?() ?? KeyboardDrawerStatus(summary: "On-device Apple Speech", status: "Keyboard ready")
        drawer.apply(settings: settings, theme: theme, status: info.status, engineSummary: info.summary)
    }

    private func setMenuVisible(_ visible: Bool) {
        if !visible { drawer.discardPreview() }
        if visible { closeEmoji() }
        isMenuVisible = visible
        drawer.isHidden = !visible
        pad.isHidden = visible
        menuButton.isHidden = visible
        micButton.isHidden = visible
        if visible { hideNotice() }
        refreshSuggestions()
        refreshDrawer()
        onMenuChanged?()
    }

    func showNotice(_ message: String, action: String? = "Undo", seconds: TimeInterval = 6, undo: @escaping () -> Void) {
        closeEmoji()
        offersUndo = false
        noticeAction = undo
        notice.setTitle(action.map { message + "  ·  " + $0 } ?? message, for: .normal)
        notice.isHidden = false
        suggestionBar.isHidden = true
        UIAccessibility.post(notification: .announcement, argument: message)
        noticeTimer?.invalidate()
        noticeTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in self?.hideNotice() }
    }

    private func hideNotice() {
        noticeTimer?.invalidate()
        noticeTimer = nil
        noticeAction = nil
        offersUndo = false
        notice.isHidden = true
        refreshSuggestions()
    }

    // MARK: Undoing a dictation
    /// Offers to take out text that was just added. `replaced` is the selected text it took the place of.
    func offerUndo(_ message: String, of text: String, replaced: String?) {
        endUndo()
        showNotice(message, seconds: 15) { [weak self] in self?.undo(text, replaced: replaced) }
        offersUndo = true
    }

    /// Something was typed since the last dictation.
    var hasTyped: Bool { !offersUndo }

    /// Takes out text that was just added, as far as it is still in front of the cursor.
    func undo(_ text: String, replaced: String?) {
        onUndo?()
        var steps = TextUndo(text)
        undoTimer?.invalidate()
        let timer = Timer(timeInterval: 0.03, repeats: true) { [weak self] timer in
            guard let self, let proxy = self.document?() else { return timer.invalidate() }
            // Text selected since then would be deleted instead.
            let step: TextUndo.Step = proxy.selectedText?.isEmpty == false ? .stopped(removed: false) : steps.next(before: self.before)
            switch step {
            case .wait: return
            case .delete(let count): for _ in 0..<count { proxy.deleteBackward() }
            case .done:
                self.endUndo()
                if let replaced {
                    proxy.insertText(replaced)
                    self.showNotice("Undone", action: nil, seconds: 3) {}
                } else {
                    self.showNotice("Removed", action: "Put back", seconds: 15) { [weak self] in
                        self?.document?()?.insertText(text)
                        self?.offerUndo("Put back", of: text, replaced: nil)
                        self?.refreshFromDocument()
                    }
                    self.offersUndo = true
                }
                self.refreshFromDocument()
            case .stopped(let removed):
                self.endUndo()
                self.showNotice(removed ? "Only part was removed" : "Text has changed, not undone", action: nil, seconds: 4) {}
                self.refreshFromDocument()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        undoTimer = timer
    }

    private func endUndo() {
        undoTimer?.invalidate()
        undoTimer = nil
        if offersUndo { hideNotice() }
    }

    func showEditMessage(_ message: String) {
        drawer.show(message: message)
        if !isMenuVisible { setMenuVisible(true) } else { refreshDrawer() }
    }

    func showEdit(_ source: String, _ result: String, by service: String) {
        drawer.show(source: source, result: result, by: service)
        if !isMenuVisible { setMenuVisible(true) } else { refreshDrawer() }
    }

    @objc private func toggleMenu() { setMenuVisible(!isMenuVisible) }
    @objc private func dictate() { endUndo(); onDictate?() }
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

    /// The highlighted word is the one that space will type.
    func setSlots(_ slots: [String], highlighted: String?) {
        for (index, button) in buttons.enumerated() {
            let title = index < slots.count ? slots[index] : ""
            UIView.performWithoutAnimation {
                button.setTitle(title, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 17, weight: title == highlighted && !title.isEmpty ? .semibold : .regular)
                button.layoutIfNeeded()
            }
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

    func apply(snapshot: DictationSessionSnapshot, paused: Bool = false) {
        retryButton.setTitle(paused ? "Continue" : "Retry", for: .normal)
        actionButton.isHidden = paused
        doneButton.isHidden = snapshot.phase == .launching || snapshot.phase == .ready || snapshot.phase == .failed || snapshot.phase == .processing
        if paused, snapshot.phase == .recording {
            waveform.isHidden = true
            waveform.isAnimating = false
            previewLabel.isHidden = true
            statusLabel.text = "Recording paused"
            routeLabel.text = "iOS stopped the microphone. What you said is safe. Tap ✓ to insert it, or continue."
            actionRow.isHidden = false
            statusTopToWaveform?.isActive = false
            statusTopToChrome?.isActive = true
            return
        }
        waveform.level = CGFloat(snapshot.audioLevel)
        waveform.isAnimating = snapshot.phase == .recording
        actionRow.isHidden = true
        previewLabel.isHidden = true
        waveform.isHidden = false
        switch snapshot.phase {
        case .recording:
            statusLabel.text = "Listening"
            routeLabel.text = KeyboardDevice.microphone(snapshot.inputRouteName)
            if let preview = KeyboardTranscriptInsertion.livePreview(from: snapshot) {
                previewLabel.text = preview
                previewLabel.isHidden = false
            }
        case .processing:
            statusLabel.text = "Transcribing…"
            routeLabel.text = KeyboardDevice.microphone(snapshot.inputRouteName)
            waveform.isAnimating = true
            waveform.level = 0.35
            if let preview = KeyboardTranscriptInsertion.livePreview(from: snapshot) {
                previewLabel.text = preview
                previewLabel.isHidden = false
            }
        case .launching, .ready:
            statusLabel.text = "Opening FlowVoice"
            routeLabel.text = "Starting the microphone…"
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
            routeLabel.text = KeyboardDevice.microphone()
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
        doneButton.accessibilityLabel = "Insert"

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
