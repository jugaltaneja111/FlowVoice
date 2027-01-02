import UIKit
import FlowVoiceCore

/// The keys. It draws them and passes touches to `KeyPad`, which decides what they type.
final class KeyboardPadView: UIView {
    struct Setup: Equatable {
        var width: CGFloat = 0
        var sizes = KeyboardSizes.fitting(width: 393, landscape: false)
        var field = KeyboardField.text
        var globe = false
        var emoji = false
        var currency = "$"
        var returnSymbol = "return.left"
        var returnLabel = "return"
        var returnIsBlue = false
    }

    var onEffect: ((KeyEffect) -> Void)?
    /// Handles the globe key's touches, which only UIKit can turn into the keyboard list.
    let globeButton = UIButton(type: .custom)

    private(set) var setup = Setup()
    private var pad = KeyPad(width: 393) { KeyboardLayout(page: $0, width: 393, sizes: .fitting(width: 393, landscape: false)) }
    private var theme = KeyboardTheme.dark
    private var caps: [KeyCap] = []
    private var shown: KeyboardLayout?
    private var touchIDs: [ObjectIdentifier: Int] = [:]
    private var nextID = 0
    private let callout = KeyCallout()
    private let choicesView = KeyChoicesView()
    private let trail = SwipeTrail()
    private var calloutHide: DispatchWorkItem?
    /// Sliding over the letters writes a word.
    var swipes = false {
        didSet { pad.swipes = swipes }
    }
    var swipeKeys: SwipeKeys? { SwipeKeys(pad.layout) }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = UIColor(white: 0, alpha: 0.001)
        globeButton.isHidden = true
        globeButton.accessibilityLabel = "Next keyboard"
        addSubview(globeButton)
        addSubview(trail)
        addSubview(callout)
        addSubview(choicesView)
    }

    required init?(coder: NSCoder) { nil }

    // MARK: State
    func apply(theme: KeyboardTheme) {
        guard theme != self.theme || shown == nil else { return }
        self.theme = theme
        refresh(rebuild: true)
    }

    func apply(setup: Setup) {
        guard setup != self.setup, setup.width > 0 else { return }
        self.setup = setup
        let make: @Sendable (KeyboardPage) -> KeyboardLayout = {
            KeyboardLayout(page: $0, width: setup.width, sizes: setup.sizes, field: setup.field, globe: setup.globe, emoji: setup.emoji, currency: setup.currency)
        }
        pad.resize(width: setup.width, make: make)
        pad.pulls = setup.sizes.tablet ? setup.currency : nil
        touchIDs.removeAll()
        refresh(rebuild: true)
    }

    func show(_ page: KeyboardPage) {
        pad.show(page)
        refresh()
    }

    func suggestCapital(_ capital: Bool) {
        let before = pad.shift
        pad.suggestCapital(capital)
        if before != pad.shift { refresh() }
    }

    // MARK: Touches
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            nextID += 1
            touchIDs[ObjectIdentifier(touch)] = nextID
            run(pad.down(nextID, touch.location(in: self), touch.timestamp))
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let id = touchIDs[ObjectIdentifier(touch)] else { continue }
            run(pad.move(id, touch.location(in: self), touch.timestamp))
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard let id = touchIDs.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            run(pad.up(id, touch.location(in: self), touch.timestamp))
        }
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            guard let id = touchIDs.removeValue(forKey: ObjectIdentifier(touch)) else { continue }
            run(pad.cancel(id))
        }
    }

    /// The keyboard is going away with fingers still on it.
    func releaseAll() {
        for id in touchIDs.values { run(pad.cancel(id)) }
        touchIDs.removeAll()
    }

    private func run(_ effects: [KeyEffect]) {
        refresh()
        for effect in effects {
            if case .hold(let touch, let delay) = effect {
                let key = pad.letter(under: touch)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                    guard let self else { return }
                    let effects = self.pad.held(touch, key: key, ProcessInfo.processInfo.systemUptime)
                    if !effects.isEmpty { self.run(effects) }
                }
            } else { onEffect?(effect) }
        }
    }

    // MARK: Drawing
    private func refresh(rebuild: Bool = false) {
        UIView.performWithoutAnimation {
            if rebuild || shown != pad.layout { layoutKeys() }
            let pressed = pad.pressed
            for (index, cap) in caps.enumerated() { style(cap, index, pressed.contains(index)) }
            drawCallouts()
            trail.show(pad.trail, colour: theme.text)
        }
    }

    private func layoutKeys() {
        let layout = pad.layout
        shown = layout
        while caps.count < layout.keys.count {
            let cap = KeyCap()
            insertSubview(cap, belowSubview: globeButton)
            caps.append(cap)
        }
        while caps.count > layout.keys.count { caps.removeLast().removeFromSuperview() }
        globeButton.isHidden = true
        for (index, key) in layout.keys.enumerated() {
            let cap = caps[index]
            cap.frame = key.frame
            cap.reset()
            cap.activate = { [weak self] in self?.tap(index) }
            if key.kind == .globe {
                globeButton.isHidden = false
                globeButton.frame = key.frame.insetBy(dx: -setup.sizes.gap / 2, dy: -setup.sizes.row / 2)
            }
        }
    }

    private func style(_ cap: KeyCap, _ index: Int, _ pressed: Bool) {
        let kind = pad.layout.keys[index].kind
        let digits = pad.layout.page == .digits
        var isDigit = false
        if digits, case .character(let value) = kind { isDigit = value.first?.isNumber == true }
        if case .character = kind { cap.look = !digits ? .key : isDigit ? .digit : .separator } else { cap.look = digits ? .plain : .key }
        // The button above the globe speaks for it.
        cap.isAccessibilityElement = kind != .globe
        var fill = theme.key, tint = theme.text
        switch kind {
        case .character:
            let title = pad.title(index) ?? ""
            let capital = title.first?.isUppercase == true
            let sign = pad.sign(index)
            cap.sign = sign.map { $0.pulled ? "" : $0.text }
            cap.letters = digits ? KeyboardLayout.letters(under: title) : nil
            if digits { cap.set(text: title, size: isDigit ? 22 : 24) } else if let sign, sign.pulled { cap.set(text: sign.text, size: 26) } else { cap.set(text: title, size: title.count > 1 ? 17 : pad.layout.page == .letters && title.first?.isLetter == true ? (capital ? 22.4 : 24.5) : 22) }
            cap.accessibilityLabel = title
            // An iPad key, and a large number key, darkens instead of showing its letter above the finger.
            if setup.sizes.tablet || digits, pressed { fill = theme.keyPressed }
        case .shift:
            fill = pad.shift != .off && theme.isDark ? UIColor(white: 1, alpha: 0.32) : theme.keyAlt
            let name = pad.shift == .locked ? "capslock.fill" : pad.shift == .on ? "shift.fill" : "shift"
            cap.set(symbol: name, size: 19)
            cap.accessibilityLabel = pad.shift == .locked ? "caps lock" : "shift"
        case .delete:
            fill = theme.keyAlt
            cap.set(symbol: pressed ? "delete.left.fill" : "delete.left", size: digits ? 22.5 : 19)
            cap.accessibilityLabel = "delete"
        case .page(let page):
            fill = theme.keyAlt
            if page == .digits { cap.set(symbol: "circle.grid.3x3.fill", size: 19) } else { cap.set(text: page == .letters ? "ABC" : page == .numbers ? "123" : "#+=", size: 17.75) }
            cap.accessibilityLabel = page == .letters ? "letters" : page == .numbers ? "numbers" : page == .symbols ? "symbols" : "number pad"
        case .space:
            cap.set(text: "FlowVoice", size: 16)
            cap.accessibilityLabel = "space"
        case .globe:
            fill = theme.keyAlt
            cap.set(symbol: "globe", size: 19)
            cap.accessibilityLabel = nil
        case .emoji:
            fill = theme.keyAlt
            cap.set(symbol: "face.smiling", size: 21)
            cap.accessibilityLabel = "emoji"
        case .dismiss:
            fill = theme.keyAlt
            cap.set(symbol: "keyboard.chevron.compact.down", size: 19)
            cap.accessibilityLabel = "hide keyboard"
        case .enter:
            fill = setup.returnIsBlue ? UIColor(red: 0, green: 122 / 255, blue: 1, alpha: 1) : theme.keyAlt
            if setup.returnIsBlue { tint = .white }
            cap.set(symbol: setup.returnSymbol, size: 19)
            cap.accessibilityLabel = setup.returnLabel
        }
        if case .character = kind {} else if pressed { fill = theme.keyPressed }
        // Apple's number pad draws only its digits as keys.
        if digits, !isDigit, !pressed { fill = .clear }
        cap.backgroundColor = fill
        cap.tint = tint
        cap.legendsHidden = pad.isTrackpad
    }

    private func drawCallouts() {
        // Above the top row there is only the bar with the suggestions.
        let top = -setup.sizes.header + 1
        if let choices = pad.choices {
            var frame = choices.frame
            frame.origin.y = max(frame.minY, top)
            choicesView.show(choices, frame: frame, theme: theme)
        } else { choicesView.isHidden = true }

        if !setup.sizes.tablet, let key = pad.preview, let title = pad.title(key) {
            calloutHide?.cancel()
            calloutHide = nil
            callout.show(title, over: pad.layout.keys[key].frame, in: bounds.width, top: top, theme: theme)
        } else if !callout.isHidden, calloutHide == nil {
            // Stays a moment, so a quick tap can be seen.
            let work = DispatchWorkItem { [weak self] in
                self?.callout.isHidden = true
                self?.calloutHide = nil
            }
            calloutHide = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (pad.choices == nil ? 0.05 : 0), execute: work)
        }
    }

    /// For VoiceOver and Switch Control.
    private func tap(_ index: Int) {
        guard pad.layout.keys.indices.contains(index) else { return }
        let frame = pad.layout.keys[index].frame
        let point = CGPoint(x: frame.midX, y: frame.midY)
        nextID += 1
        let now = ProcessInfo.processInfo.systemUptime
        run(pad.down(nextID, point, now))
        run(pad.up(nextID, point, now))
    }
}

private final class KeyCap: UIView {
    /// A key of the keyboard, a digit of the number pad, or its separator and other signs, which have no key around them.
    enum Look { case key, digit, separator, plain }
    private let label = UILabel()
    private let image = UIImageView()
    private let small = UILabel()
    private let under = UILabel()
    private var symbol = ""
    private var size: CGFloat = 0
    var activate: (() -> Void)?
    var tint: UIColor = .white {
        didSet { if tint != oldValue { label.textColor = tint; image.tintColor = tint; small.textColor = tint.withAlphaComponent(0.55); under.textColor = tint } }
    }
    var look = Look.key {
        didSet { if look != oldValue { setNeedsLayout() } }
    }
    /// The letters under a digit.
    var letters: String? {
        didSet {
            guard letters != oldValue else { return }
            // The space after the last letter would push the word to the left.
            under.attributedText = letters.map {
                let text = NSMutableAttributedString(string: $0, attributes: [.font: UIFont.systemFont(ofSize: 9.5, weight: .semibold), .kern: 1.8])
                text.addAttribute(.kern, value: 0, range: NSRange(location: text.length - 1, length: 1))
                return text
            }
        }
    }
    /// The sign above an iPad's letter. Nil when the key has none; empty while the sign fills the key.
    var sign: String? {
        didSet {
            guard sign != oldValue else { return }
            small.text = sign
            if (sign ?? "").isEmpty != (oldValue ?? "").isEmpty { setNeedsLayout() }
        }
    }
    var legendsHidden = false {
        didSet { if legendsHidden != oldValue { label.alpha = legendsHidden ? 0 : 1; image.alpha = label.alpha; small.alpha = label.alpha; under.alpha = label.alpha } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .keyboardKey
        layer.cornerRadius = 8
        layer.cornerCurve = .continuous
        label.textAlignment = .center
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.6
        label.textColor = tint
        image.contentMode = .center
        image.tintColor = tint
        small.textAlignment = .center
        small.font = .systemFont(ofSize: 13)
        small.textColor = tint.withAlphaComponent(0.55)
        addSubview(label)
        addSubview(image)
        addSubview(small)
        under.textAlignment = .center
        under.textColor = tint
        addSubview(under)
    }
    required init?(coder: NSCoder) { nil }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The letter makes room for the sign above it.
        label.frame = (sign ?? "").isEmpty ? bounds : CGRect(x: 0, y: bounds.height * 0.24, width: bounds.width, height: bounds.height * 0.76)
        small.frame = CGRect(x: 0, y: 4, width: bounds.width, height: 16)
        image.frame = bounds
        layer.cornerRadius = min(look == .key ? 8 : 10, bounds.height / 4)
        // Measured on Apple's number pad. A phone on its side has no room for the letters.
        let roomy = look == .digit && bounds.height >= 40
        under.isHidden = !roomy
        if look == .separator { label.frame = bounds.offsetBy(dx: 0, dy: -3.5) }
        if roomy {
            label.frame = CGRect(x: 0, y: bounds.height * 0.4 - 15, width: bounds.width, height: 30)
            under.frame = CGRect(x: 0, y: bounds.height * 0.813 - 7, width: bounds.width, height: 14)
        }
    }
    override func accessibilityActivate() -> Bool { activate?(); return true }

    func reset() { symbol = ""; size = 0; label.text = nil; image.image = nil; sign = nil; letters = nil }

    func set(text: String, size: CGFloat) {
        if label.text != text { label.text = text }
        if self.size != size { self.size = size; label.font = .systemFont(ofSize: size) }
    }
    func set(symbol: String, size: CGFloat) {
        guard symbol != self.symbol || size != self.size else { return }
        self.symbol = symbol
        self.size = size
        image.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .regular))
    }
}

/// The line that follows a finger writing a word. It fades out behind the finger.
private final class SwipeTrail: UIView {
    private let line = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        line.fillColor = nil
        line.lineWidth = 5
        line.lineCap = .round
        line.lineJoin = .round
        line.opacity = 0
        layer.addSublayer(line)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ points: [CGPoint]?, colour: UIColor) {
        guard let points, points.count > 1 else {
            // The layer fades by itself when it is not told otherwise.
            if line.opacity > 0 { CATransaction.begin(); CATransaction.setDisableActions(false); CATransaction.setAnimationDuration(0.2); line.opacity = 0; CATransaction.commit() }
            return
        }
        let path = UIBezierPath(), recent = points.suffix(40)
        path.move(to: recent.first!)
        for point in recent.dropFirst() { path.addLine(to: point) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.path = path.cgPath
        line.strokeColor = colour.withAlphaComponent(0.45).cgColor
        line.opacity = 1
        CATransaction.commit()
    }
}

/// The enlarged letter above a pressed key, joined to the key like Apple's.
private final class KeyCallout: UIView {
    private let shape = CAShapeLayer()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        shape.shadowColor = UIColor.black.cgColor
        shape.shadowOpacity = 0.22
        shape.shadowRadius = 5
        shape.shadowOffset = CGSize(width: 0, height: 1)
        layer.addSublayer(shape)
        label.textAlignment = .center
        addSubview(label)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ title: String, over key: CGRect, in width: CGFloat, top: CGFloat, theme: KeyboardTheme) {
        let left = max(2, key.minX - 12), right = min(width - 2, key.maxX + 12)
        let headTop = max(top, key.minY - 58)
        let headBottom = headTop + 42
        let joint = min(key.maxY - 12, max(headBottom + 14, key.minY + 6))
        let r: CGFloat = 12, k: CGFloat = 8
        let path = UIBezierPath()
        path.move(to: CGPoint(x: left, y: headTop + r))
        path.addArc(withCenter: CGPoint(x: left + r, y: headTop + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        path.addLine(to: CGPoint(x: right - r, y: headTop))
        path.addArc(withCenter: CGPoint(x: right - r, y: headTop + r), radius: r, startAngle: 1.5 * .pi, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: right, y: headBottom))
        let middle = (headBottom + joint) / 2
        path.addCurve(to: CGPoint(x: key.maxX, y: joint), controlPoint1: CGPoint(x: right, y: middle), controlPoint2: CGPoint(x: key.maxX, y: middle))
        path.addLine(to: CGPoint(x: key.maxX, y: key.maxY - k))
        path.addArc(withCenter: CGPoint(x: key.maxX - k, y: key.maxY - k), radius: k, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        path.addLine(to: CGPoint(x: key.minX + k, y: key.maxY))
        path.addArc(withCenter: CGPoint(x: key.minX + k, y: key.maxY - k), radius: k, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: key.minX, y: joint))
        path.addCurve(to: CGPoint(x: left, y: headBottom), controlPoint1: CGPoint(x: key.minX, y: middle), controlPoint2: CGPoint(x: left, y: middle))
        path.close()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.path = path.cgPath
        shape.shadowPath = path.cgPath
        shape.fillColor = theme.callout.cgColor
        CATransaction.commit()
        label.text = title
        label.textColor = theme.text
        label.font = .systemFont(ofSize: title.count > 1 ? 20 : 36, weight: .regular)
        label.frame = CGRect(x: left, y: headTop, width: right - left, height: 48)
        isHidden = false
    }
}

private final class KeyChoicesView: UIView {
    private var labels: [UILabel] = []
    private let highlight = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isHidden = true
        layer.cornerRadius = 12
        layer.cornerCurve = .continuous
        layer.shadowOpacity = 0.22
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 1)
        highlight.backgroundColor = UIColor(red: 0, green: 122 / 255, blue: 1, alpha: 1)
        highlight.layer.cornerRadius = 8
        highlight.layer.cornerCurve = .continuous
        addSubview(highlight)
    }
    required init?(coder: NSCoder) { nil }

    func show(_ choices: KeyChoices, frame: CGRect, theme: KeyboardTheme) {
        self.frame = frame
        backgroundColor = theme.callout
        while labels.count < choices.options.count {
            let label = UILabel()
            label.textAlignment = .center
            label.font = .systemFont(ofSize: 24)
            addSubview(label)
            labels.append(label)
        }
        for (index, label) in labels.enumerated() {
            label.isHidden = index >= choices.options.count
            guard !label.isHidden else { continue }
            label.text = choices.options[index]
            label.textColor = index == choices.selected ? .white : theme.text
            label.frame = CGRect(x: 4 + CGFloat(index) * choices.cell, y: 4, width: choices.cell, height: frame.height - 8)
        }
        highlight.frame = labels[choices.selected].frame
        isHidden = false
    }
}
