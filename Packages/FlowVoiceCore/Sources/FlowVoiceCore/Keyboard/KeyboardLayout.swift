import Foundation

/// `digits` is the pad of large number keys for fields that take nothing else.
public enum KeyboardPage: Hashable, Sendable { case letters, numbers, symbols, digits }

public enum KeyKind: Hashable, Sendable {
    case character(String), shift, delete, page(KeyboardPage), space, enter, globe, emoji, dismiss
}

public struct KeyboardKey: Equatable, Sendable {
    public var kind: KeyKind
    public var frame: CGRect
}

/// What the field wants on the bottom row.
public enum KeyboardField: Hashable, Sendable {
    case text, email, url, search
    /// Only numbers, such as an amount. The separator is nil where the field takes whole numbers.
    case digits(separator: String?)
    var isDigits: Bool { if case .digits = self { return true } else { return false } }
}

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
        if page == .digits {
            let pad = Self.digits(width: width, sizes: sizes, field: field, globe: globe)
            keys = pad.keys
            letterWidth = pad.unit
            return
        }
        // The signs lead back to the number pad, so no key of the full keyboard is out of reach.
        let letters = KeyKind.page(page == .letters ? .numbers : field.isDigits ? .digits : .letters)
        if sizes.tablet {
            let unit = (width - 2 * side - 10 * gap) / 11
            letterWidth = unit
            keys = Self.tablet(page: page, other: letters, width: width, unit: unit, sizes: sizes, field: field, globe: globe, emoji: emoji, currency: currency)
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
        case .digits: break
        }
        keys.append(KeyboardKey(kind: .delete, frame: rect(width - side - edge, 2, edge)))

        let wide = unit * 2.5 + gap * 1.5
        var x = side
        let small = (wide - gap) / 2
        let more: [KeyKind] = (globe ? [.globe] : []) + (emoji ? [.emoji] : [])
        // With two more keys, all three are a little narrower and take some of the space bar.
        let each = more.isEmpty ? wide : more.count == 1 ? small : small * 0.88
        for kind in [letters] + more {
            keys.append(KeyboardKey(kind: kind, frame: rect(x, 3, each)))
            x += each + gap
        }
        let right = width - side - wide
        let extra: [(String, CGFloat)]
        switch field {
        case .text, .digits: extra = []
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
    private static func tablet(page: KeyboardPage, other: KeyKind, width: CGFloat, unit: CGFloat, sizes: KeyboardSizes, field: KeyboardField,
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
        case .digits: break
        }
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

    /// Apple's number pad: three columns of large keys, with delete after the zero. Its free corner holds the separator
    /// and the way to the full keyboard. Where there is more room than large keys need, that way is beside the pad.
    private static func digits(width: CGFloat, sizes: KeyboardSizes, field: KeyboardField, globe: Bool) -> (keys: [KeyboardKey], unit: CGFloat) {
        let gap = sizes.gap, wide = width >= 500
        // Apple's pad reaches nearer to the edges of a phone than its letters do.
        let side = wide ? sizes.side : min(sizes.side, 4.7)
        let block = min(width - 2 * side, wide ? 480 : width), left = (width - block) / 2
        // The rows keep their places, so the keyboard keeps its height. The keys grow into the space between them.
        let grow = max(0, sizes.row - 6)
        let unit = (block - 2 * gap) / 3
        var keys: [KeyboardKey] = []
        func add(_ kind: KeyKind, _ x: CGFloat, _ row: Int, _ w: CGFloat) {
            keys.append(KeyboardKey(kind: kind, frame: CGRect(x: x, y: CGFloat(row) * (sizes.key + sizes.row) - grow / 2, width: w, height: sizes.key + grow)))
        }
        for digit in 1...9 {
            let (row, column) = (digit - 1).quotientAndRemainder(dividingBy: 3)
            add(.character(String(digit)), left + CGFloat(column) * (unit + gap), row, unit)
        }
        var separator: String?
        if case .digits(let value) = field { separator = value }
        let ways: [KeyKind] = [.page(.letters)] + (globe ? [.globe] : [])
        var corner: [KeyKind] = separator.map { [.character($0)] } ?? []
        if wide {
            let each = min(72, (left - sizes.side - CGFloat(ways.count) * gap) / CGFloat(ways.count))
            for (index, kind) in ways.enumerated() { add(kind, sizes.side + CGFloat(index) * (each + gap), 3, each) }
            if sizes.tablet { add(.dismiss, width - sizes.side - each, 3, each) }
        } else { corner = ways + corner }
        if !corner.isEmpty {
            let each = (unit - CGFloat(corner.count - 1) * gap) / CGFloat(corner.count)
            for (index, kind) in corner.enumerated() { add(kind, left + CGFloat(index) * (each + gap), 3, each) }
        }
        // Nothing to put in the corner: the zero takes it.
        add(.character("0"), corner.isEmpty ? left : left + unit + gap, 3, corner.isEmpty ? unit * 2 + gap : unit)
        add(.delete, left + 2 * (unit + gap), 3, unit)
        return (keys, unit)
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
        let first = keys[0].frame
        let row = min(3, max(0, Int(((point.y - first.minY + (rowHeight - first.height) / 2) / rowHeight).rounded(.down))))
        let y = first.minY + CGFloat(row) * rowHeight
        let nearest = keys.indices.filter { abs(keys[$0].frame.minY - y) < 1 }.min { distance($0, point.x) < distance($1, point.x) }
        // Beside a number pad on a wide screen there is a lot of nothing.
        if page == .digits, let nearest, distance(nearest, point.x) > 24 { return nil }
        return nearest
    }
    private func distance(_ index: Int, _ x: CGFloat) -> CGFloat {
        let frame = keys[index].frame
        return max(0, frame.minX - x, x - frame.maxX)
    }

    /// The letters Apple shows under a digit of its number pad.
    public static func letters(under digit: String) -> String? {
        ["2": "ABC", "3": "DEF", "4": "GHI", "5": "JKL", "6": "MNO", "7": "PQRS", "8": "TUV", "9": "WXYZ"][digit]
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
