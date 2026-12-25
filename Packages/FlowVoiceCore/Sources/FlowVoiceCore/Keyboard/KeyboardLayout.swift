import Foundation

public enum KeyboardPage: Hashable, Sendable { case letters, numbers, symbols }

public enum KeyKind: Hashable, Sendable {
    case character(String), shift, delete, page(KeyboardPage), space, enter, globe, emoji, dismiss
}

public struct KeyboardKey: Equatable, Sendable {
    public var kind: KeyKind
    public var frame: CGRect
}

/// What the field wants on the bottom row.
public enum KeyboardField: Hashable, Sendable { case text, email, url, search }

public struct KeyboardSizes: Equatable, Sendable {
    public var side: CGFloat, gap: CGFloat, key: CGFloat, row: CGFloat, bottom: CGFloat, header: CGFloat
    /// A docked iPad keyboard: wide keys, and a key that puts the keyboard away.
    public var tablet = false
    public var keysHeight: CGFloat { key * 4 + row * 3 }
    public var total: CGFloat { header + keysHeight + bottom }

    /// An iPad's floating keyboard is as narrow as a phone's and uses the phone's keys.
    public static func fitting(width: CGFloat, tablet: Bool) -> KeyboardSizes {
        guard tablet, width >= 500 else { return fitting(width: width, landscape: width >= 500) }
        let key: CGFloat = width < 800 ? 50 : width < 1000 ? 54 : 58
        return KeyboardSizes(side: 6, gap: width < 1000 ? 6 : 8, key: key, row: width < 1000 ? 9 : 10, bottom: 8, header: 58, tablet: true)
    }

    /// Measured on Apple's keyboard by the OpenWhispr project.
    public static func fitting(width: CGFloat, landscape: Bool) -> KeyboardSizes {
        if landscape { return KeyboardSizes(side: 4, gap: 6, key: 28, row: 8, bottom: 4, header: 46) }
        if width >= 414 { return KeyboardSizes(side: 6.5, gap: 6, key: 45, row: 11, bottom: 5, header: 56) }
        if width < 375 { return KeyboardSizes(side: 6.5, gap: 6, key: 39, row: 10, bottom: 3, header: 54) }
        return KeyboardSizes(side: 6.5, gap: 6, key: 43, row: 11, bottom: 3, header: 56)
    }
}

public struct KeyboardLayout: Equatable, Sendable {
    public let page: KeyboardPage
    public let keys: [KeyboardKey]
    public let letterWidth: CGFloat
    private let rowHeight: CGFloat

    public init(page: KeyboardPage, width: CGFloat, sizes: KeyboardSizes, field: KeyboardField = .text,
                globe: Bool = false, emoji: Bool = false, currency: String = "$") {
        // Addresses hold no emoji, and their extra keys leave no room for one.
        let emoji = emoji && field != .email && field != .url
        self.page = page
        let gap = sizes.gap, side = sizes.side, pitch = sizes.key + sizes.row
        rowHeight = pitch
        if sizes.tablet {
            let unit = (width - 2 * side - 10 * gap) / 11
            letterWidth = unit
            keys = Self.tablet(page: page, width: width, unit: unit, sizes: sizes, field: field, globe: globe, emoji: emoji, currency: currency)
            return
        }
        let unit = max(1, (width - 2 * side - 9 * gap) / 10)
        letterWidth = unit
        var keys: [KeyboardKey] = []
        func rect(_ x: CGFloat, _ row: Int, _ w: CGFloat) -> CGRect { CGRect(x: x, y: CGFloat(row) * pitch, width: w, height: sizes.key) }
        func centred(_ titles: [String], _ row: Int, _ w: CGFloat) {
            var x = (width - CGFloat(titles.count) * w - CGFloat(titles.count - 1) * gap) / 2
            for title in titles { keys.append(KeyboardKey(kind: .character(title), frame: rect(x, row, w))); x += w + gap }
        }
        func split(_ text: String) -> [String] { text.map(String.init) }
        let edge = unit * 1.35
        switch page {
        case .letters:
            centred(split("qwertyuiop"), 0, unit)
            centred(split("asdfghjkl"), 1, unit)
            keys.append(KeyboardKey(kind: .shift, frame: rect(side, 2, edge)))
            centred(split("zxcvbnm"), 2, unit)
        case .numbers, .symbols:
            let first = page == .numbers
            // The other currency is a long press away.
            centred(first ? split("1234567890") : split("[]{}#%^*+="), 0, unit)
            centred(first ? ["-", "/", ":", ";", "(", ")", currency, "&", "@", "\""] : ["_", "\\", "|", "~", "<", ">", "€", "£", "¥", "•"], 1, unit)
            keys.append(KeyboardKey(kind: .page(first ? .symbols : .numbers), frame: rect(side, 2, edge)))
            let space = width - 2 * side - 2 * edge - 2 * (gap + unit * 0.35)
            centred([".", ",", "?", "!", "'"], 2, (space - 4 * gap) / 5)
        }
        keys.append(KeyboardKey(kind: .delete, frame: rect(width - side - edge, 2, edge)))

        let wide = unit * 2.5 + gap * 1.5
        var x = side
        let small = (wide - gap) / 2
        let more: [KeyKind] = (globe ? [.globe] : []) + (emoji ? [.emoji] : [])
        // With two more keys, all three are a little narrower and take some of the space bar.
        let each = more.isEmpty ? wide : more.count == 1 ? small : small * 0.88
        for kind in [.page(page == .letters ? .numbers : .letters)] + more {
            keys.append(KeyboardKey(kind: kind, frame: rect(x, 3, each)))
            x += each + gap
        }
        let right = width - side - wide
        let extra: [(String, CGFloat)]
        switch field {
        case .text: extra = []
        case .email: extra = [("@", small), (".", small)]
        case .url: extra = [(".", small), ("/", small), (".com", small * 1.25)]
        case .search: extra = [(".", unit)]
        }
        let taken = extra.reduce(CGFloat(0)) { $0 + $1.1 + gap }
        keys.append(KeyboardKey(kind: .space, frame: rect(x, 3, right - gap - taken - x)))
        x = right - taken
        for (title, w) in extra { keys.append(KeyboardKey(kind: .character(title), frame: rect(x, 3, w))); x += w + gap }
        keys.append(KeyboardKey(kind: .enter, frame: rect(right, 3, wide)))
        self.keys = keys
    }

    /// Apple's rows on an iPad: delete and return end the letter rows, and there is a shift on both sides.
    private static func tablet(page: KeyboardPage, width: CGFloat, unit: CGFloat, sizes: KeyboardSizes, field: KeyboardField,
                               globe: Bool, emoji: Bool, currency: String) -> [KeyboardKey] {
        var keys: [KeyboardKey] = []
        /// The last key fills what is left of the row, unless another is named.
        func row(_ number: Int, from start: CGFloat = 0, _ kinds: [(KeyKind, CGFloat)], filling: KeyKind? = nil) {
            let fill = kinds.firstIndex { $0.0 == filling } ?? kinds.count - 1
            let others = kinds.indices.filter { $0 != fill }.reduce(CGFloat(0)) { $0 + kinds[$1].1 }
            let rest = width - 2 * sizes.side - start - others - CGFloat(kinds.count - 1) * sizes.gap
            var x = sizes.side + start
            for (index, kind) in kinds.enumerated() {
                let wide = index == fill ? rest : kind.1
                keys.append(KeyboardKey(kind: kind.0, frame: CGRect(x: x, y: CGFloat(number) * (sizes.key + sizes.row), width: wide, height: sizes.key)))
                x += wide + sizes.gap
            }
        }
        func letters(_ titles: [String]) -> [(KeyKind, CGFloat)] { titles.map { (.character($0), unit) } }
        func split(_ text: String) -> [String] { text.map(String.init) }
        let marks: [String]
        switch field {
        case .email: marks = ["@", "."]
        case .url: marks = ["/", "."]
        default: marks = [",", "."]
        }
        switch page {
        case .letters:
            row(0, letters(split("qwertyuiop")) + [(.delete, unit)])
            row(1, from: unit / 2, letters(split("asdfghjkl")) + [(.enter, unit)])
            row(2, [(.shift, unit)] + letters(split("zxcvbnm") + marks) + [(.shift, unit)])
        case .numbers:
            row(0, letters(split("1234567890")) + [(.delete, unit)])
            row(1, from: unit / 2, letters(["@", "#", currency, "&", "*", "(", ")", "'", "\""]) + [(.enter, unit)])
            row(2, [(.page(.symbols), unit)] + letters(split("%-/;:,.?!")) + [(.page(.symbols), unit)])
        case .symbols:
            row(0, letters(split("[]{}#%^*+=")) + [(.delete, unit)])
            row(1, from: unit / 2, letters(split("_\\|~<>€£¥")) + [(.enter, unit)])
            row(2, [(.page(.numbers), unit)] + letters(split("§•°…,.?!'")) + [(.page(.numbers), unit)])
        }
        let other = KeyKind.page(page == .letters ? .numbers : .letters)
        var bottom: [(KeyKind, CGFloat)] = [(other, unit)]
        if globe { bottom.append((.globe, unit)) }
        if emoji { bottom.append((.emoji, unit)) }
        bottom.append((.space, 0))
        if field == .url { bottom.append((.character(".com"), unit)) }
        bottom.append((other, unit * 1.5 + sizes.gap / 2))
        bottom.append((.dismiss, unit))
        row(3, bottom, filling: .space)
        return keys
    }

    /// On an iPad, pulling a letter down types the small sign above it.
    public static func pulled(_ key: String, currency: String = "$") -> String? {
        if key == "d" { return currency }
        return pulls[key]
    }
    private static let pulls: [String: String] = {
        let letters = "qwertyuiopasfghjklzxcvbnm,.", signs = "1234567890@#&*()'\"%-+=/;:!?"
        return Dictionary(uniqueKeysWithValues: zip(letters, signs).map { (String($0), String($1)) })
    }()

    /// The nearest key of the nearest row, so no gap or margin is dead.
    public func key(at point: CGPoint) -> Int? {
        guard !keys.isEmpty else { return nil }
        let row = min(3, max(0, Int(((point.y + (rowHeight - keys[0].frame.height) / 2) / rowHeight).rounded(.down))))
        let y = CGFloat(row) * rowHeight
        return keys.indices.filter { abs(keys[$0].frame.minY - y) < 1 }.min { distance($0, point.x) < distance($1, point.x) }
    }
    private func distance(_ index: Int, _ x: CGFloat) -> CGFloat {
        let frame = keys[index].frame
        return max(0, frame.minX - x, x - frame.maxX)
    }

    /// Offered when a key is held. The key itself comes first.
    public static func alternates(_ key: String) -> [String] {
        let table = ["a": "àáâäæãåā", "c": "çćč", "e": "èéêëēėę", "i": "ìíîïīį", "l": "ł", "n": "ñńṇ", "o": "òóôöœøōõ", "s": "śšßṣ",
                     "u": "ùúûüū", "y": "ÿ", "z": "žźż", "d": "ḍ", "t": "ṭ", "$": "₹€£¥", "₹": "$€£¥", "-": "–—•", "/": "\\", "&": "§", "\"": "„“”«»",
                     ".": "…", "?": "¿", "!": "¡", "'": "‘’`", "%": "‰", "=": "≠≈", "0": "°"]
        guard let others = table[key] else { return [] }
        return [key] + others.map(String.init)
    }
}
