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
        let key: CGFloat = width < 800 ? 44 : width < 1000 ? 48 : 54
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
        let unit = max(1, (width - 2 * side - 9 * gap) / 10)
        letterWidth = unit
        rowHeight = pitch
        var keys: [KeyboardKey] = []
        func rect(_ x: CGFloat, _ row: Int, _ w: CGFloat) -> CGRect { CGRect(x: x, y: CGFloat(row) * pitch, width: w, height: sizes.key) }
        func centred(_ titles: [String], _ row: Int, _ w: CGFloat) {
            var x = (width - CGFloat(titles.count) * w - CGFloat(titles.count - 1) * gap) / 2
            for title in titles { keys.append(KeyboardKey(kind: .character(title), frame: rect(x, row, w))); x += w + gap }
        }
        func split(_ text: String) -> [String] { text.map(String.init) }
        // On an iPad shift and delete reach the letters, so the row has even gaps.
        let edge = sizes.tablet ? unit * 1.5 + gap / 2 : unit * 1.35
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
            let space = width - 2 * side - 2 * edge - 2 * (sizes.tablet ? gap : gap + unit * 0.35)
            centred([".", ",", "?", "!", "'"], 2, (space - 4 * gap) / 5)
        }
        keys.append(KeyboardKey(kind: .delete, frame: rect(width - side - edge, 2, edge)))

        if sizes.tablet {
            keys += Self.tabletBottom(page: page, width: width, unit: unit, sizes: sizes, field: field, globe: globe, emoji: emoji).map { KeyboardKey(kind: $0.0, frame: rect($0.1, 3, $0.2)) }
            self.keys = keys
            return
        }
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

    /// The kind, left edge and width of each key.
    private static func tabletBottom(page: KeyboardPage, width: CGFloat, unit: CGFloat, sizes: KeyboardSizes, field: KeyboardField, globe: Bool, emoji: Bool) -> [(KeyKind, CGFloat, CGFloat)] {
        let extra: [String]
        switch field {
        case .text: extra = []
        case .email: extra = ["@", "."]
        case .url: extra = [".", "/", ".com"]
        case .search: extra = ["."]
        }
        let left: [(KeyKind, CGFloat)] = [(.page(page == .letters ? .numbers : .letters), unit * 1.25)] + (globe ? [(.globe, unit * 0.75)] : []) + (emoji ? [(.emoji, unit * 0.75)] : [])
        let right: [(KeyKind, CGFloat)] = extra.map { (.character($0), unit * 0.75) } + [(.enter, unit * 1.5 + sizes.gap / 2), (.dismiss, unit)]
        let taken = (left + right).reduce(CGFloat(0)) { $0 + $1.1 + sizes.gap }
        var x = sizes.side
        return (left + [(.space, width - 2 * sizes.side - taken)] + right).map { key in
            defer { x += key.1 + sizes.gap }
            return (key.0, x, key.1)
        }
    }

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
