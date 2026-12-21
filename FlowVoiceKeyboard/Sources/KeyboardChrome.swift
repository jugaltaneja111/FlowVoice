import UIKit

struct KeyboardTheme {
    var isDark: Bool
    var background: UIColor
    var key: UIColor
    var keyAlt: UIColor
    var keyPressed: UIColor
    var keyAltPressed: UIColor
    var text: UIColor
    var secondary: UIColor
    var shadow: UIColor
    var divider: UIColor
    var micFill: UIColor
    var micTint: UIColor
    var drawer: UIColor
    var pillFill: UIColor
    var pillText: UIColor
    var closeFill: UIColor

    static func resolve(appearance: UIKeyboardAppearance, trait: UITraitCollection) -> KeyboardTheme {
        let dark: Bool
        switch appearance {
        case .dark: dark = true
        case .light: dark = false
        default: dark = trait.userInterfaceStyle == .dark
        }
        return dark ? .dark : .light
    }

    static let dark = KeyboardTheme(
        isDark: true,
        background: UIColor(red: 0.125, green: 0.125, blue: 0.13, alpha: 1),
        key: UIColor(red: 0.28, green: 0.28, blue: 0.29, alpha: 1),
        keyAlt: UIColor(red: 0.28, green: 0.28, blue: 0.29, alpha: 1),
        keyPressed: UIColor(red: 0.55, green: 0.55, blue: 0.57, alpha: 1),
        keyAltPressed: UIColor(red: 0.38, green: 0.38, blue: 0.40, alpha: 1),
        text: .white,
        secondary: UIColor(white: 0.72, alpha: 1),
        shadow: UIColor.black.withAlphaComponent(0.45),
        divider: UIColor(white: 0.45, alpha: 0.55),
        micFill: .white,
        micTint: .black,
        drawer: UIColor(red: 0.11, green: 0.11, blue: 0.12, alpha: 1),
        pillFill: .white,
        pillText: .black,
        closeFill: UIColor(white: 0.28, alpha: 1)
    )

    static let light = KeyboardTheme(
        isDark: false,
        background: UIColor(red: 0.82, green: 0.84, blue: 0.86, alpha: 1),
        key: .white,
        keyAlt: UIColor(red: 0.68, green: 0.71, blue: 0.75, alpha: 1),
        keyPressed: UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1),
        keyAltPressed: UIColor(red: 0.78, green: 0.80, blue: 0.83, alpha: 1),
        text: .black,
        secondary: UIColor(white: 0.35, alpha: 1),
        shadow: UIColor.black.withAlphaComponent(0.28),
        divider: UIColor(white: 0.55, alpha: 0.7),
        micFill: .white,
        micTint: .black,
        drawer: UIColor(red: 0.90, green: 0.91, blue: 0.93, alpha: 1),
        pillFill: .white,
        pillText: .black,
        closeFill: UIColor(white: 0.78, alpha: 1)
    )
}

enum KeyboardMetrics {
    static let keyHeight: CGFloat = 43
    static let keyRadius: CGFloat = 8
    static let keySpacing: CGFloat = 6
    static let rowSpacing: CGFloat = 11
    static let sideInset: CGFloat = 6.5
    static let headerHeight: CGFloat = 58
    static let bottomPadding: CGFloat = 4
    static let keyboardHeight: CGFloat = headerHeight + 4 + keyHeight * 4 + rowSpacing * 3 + bottomPadding
}

final class KeyboardKeyButton: UIButton {
    var isAlt = false
    var popupEnabled = true
    var theme = KeyboardTheme.dark {
        didSet { applyTheme() }
    }

    private let popup = KeyboardKeyPopup()
    private var restColor: UIColor { isAlt ? theme.keyAlt : theme.key }
    private var pressedColor: UIColor { isAlt ? theme.keyAltPressed : theme.keyPressed }

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = KeyboardMetrics.keyRadius
        layer.cornerCurve = .continuous
        layer.shadowOffset = CGSize(width: 0, height: 1)
        layer.shadowRadius = 0
        layer.shadowOpacity = 0.18
        titleLabel?.font = .systemFont(ofSize: 22, weight: .regular)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.7
        accessibilityTraits.insert(.keyboardKey)
        clipsToBounds = false
        applyTheme()
    }

    required init?(coder: NSCoder) { nil }

    func applyTheme() {
        backgroundColor = restColor
        setTitleColor(theme.text, for: .normal)
        tintColor = theme.text
        layer.shadowColor = theme.shadow.cgColor
    }

    override var isHighlighted: Bool {
        didSet {
            backgroundColor = isHighlighted ? pressedColor : restColor
            if isHighlighted, popupEnabled, let title = currentTitle, !title.isEmpty, title.count <= 3 {
                popup.show(title: title, from: self, theme: theme)
            } else {
                popup.hide()
            }
        }
    }
}

final class KeyboardKeyPopup: UIView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 6
        layer.shadowOffset = CGSize(width: 0, height: 2)
        label.font = .systemFont(ofSize: 28, weight: .regular)
        label.textAlignment = .center
        addSubview(label)
        isHidden = true
    }

    required init?(coder: NSCoder) { nil }

    func show(title: String, from key: UIView, theme: KeyboardTheme) {
        guard let host = key.window ?? key.superview else { return }
        if superview !== host {
            removeFromSuperview()
            host.addSubview(self)
        }
        label.text = title
        label.textColor = theme.text
        backgroundColor = theme.isDark ? UIColor(white: 0.32, alpha: 1) : .white
        let keyFrame = key.convert(key.bounds, to: host)
        let width = max(keyFrame.width + 10, 44)
        let height: CGFloat = 52
        frame = CGRect(
            x: keyFrame.midX - width / 2,
            y: keyFrame.minY - height - 6,
            width: width,
            height: height
        )
        label.frame = bounds
        isHidden = false
        host.bringSubviewToFront(self)
    }

    func hide() {
        isHidden = true
        removeFromSuperview()
    }
}
