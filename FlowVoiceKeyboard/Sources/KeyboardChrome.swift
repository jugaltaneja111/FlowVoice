import UIKit

struct KeyboardTheme: Equatable {
    var isDark: Bool
    var background: UIColor
    var key: UIColor
    var keyAlt: UIColor
    var keyPressed: UIColor
    var callout: UIColor
    var text: UIColor
    var secondary: UIColor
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

    // Lets the system's own keyboard backdrop show. A fully clear view would not get touches.
    private static let clear = UIColor(white: 0, alpha: 0.001)
    // Apple's keyboard has one key colour since iOS 26. Earlier versions darken shift, delete and 123.
    private static var oneColour: Bool { if #available(iOS 26, *) { return true } else { return false } }

    // Key colours measured on Apple's keyboard by the OpenWhispr project.
    static let dark = KeyboardTheme(
        isDark: true,
        background: clear,
        key: UIColor(white: 0.73, alpha: 0.235),
        keyAlt: UIColor(white: 0.73, alpha: oneColour ? 0.235 : 0.12),
        keyPressed: UIColor(white: 1, alpha: 0.44),
        callout: UIColor(white: 80.0 / 255, alpha: 1),
        text: .white,
        secondary: UIColor(white: 0.72, alpha: 1),
        divider: UIColor(white: 1, alpha: 0.18),
        micFill: .white,
        micTint: .black,
        drawer: clear,
        pillFill: UIColor(white: 1, alpha: 0.92),
        pillText: .black,
        closeFill: UIColor(white: 0.73, alpha: 0.235)
    )

    static let light = KeyboardTheme(
        isDark: false,
        background: clear,
        key: UIColor(white: 1, alpha: 0.96),
        keyAlt: oneColour ? UIColor(white: 1, alpha: 0.96) : UIColor(red: 0.67, green: 0.69, blue: 0.73, alpha: 1),
        keyPressed: UIColor(white: 0, alpha: 0.135),
        callout: .white,
        text: .black,
        secondary: UIColor(white: 0.35, alpha: 1),
        divider: UIColor(white: 0, alpha: 0.15),
        micFill: .black,
        micTint: .white,
        drawer: clear,
        pillFill: UIColor(white: 1, alpha: 0.96),
        pillText: .black,
        closeFill: UIColor(white: 1, alpha: 0.96)
    )
}
