import Foundation

public enum ShiftState: Sendable { case off, on, locked }

public enum KeyEffect: Equatable, Sendable {
    /// Click and light tap.
    case press
    /// A mode began: the trackpad or a row of alternates.
    case tick
    case insert(String)
    case space, enter, dismiss, emoji
    case delete(held: Bool)
    case deleteEnded
    case trackpad(Bool)
    case move(steps: Int, lines: Int)
    /// A finger slid over the letters of a word. `orElse` is the letter to type when no word fits.
    case swipe(points: [CGPoint], shift: ShiftState, orElse: String?)
    /// Ask for `held(_:)` after this long.
    case hold(touch: Int, after: TimeInterval)
}

/// The row of alternates above a held key.
public struct KeyChoices: Equatable, Sendable {
    public var options: [String]
    public var selected: Int
    public var frame: CGRect
    public var cell: CGFloat

    init(_ options: [String], over key: CGRect, width: CGFloat, height: CGFloat = 46) {
        let cell = min(max(34, min(key.width, 52)), (width - 16) / CGFloat(options.count))
        let total = cell * CGFloat(options.count) + 8
        var x = key.midX - cell / 2 - 4
        // Near the right edge the row opens leftwards, with the key's own letter still under the finger.
        let leftwards = x + total > width
        if leftwards { x = key.midX + cell / 2 + 4 - total }
        x = min(max(x, 0), width - total)
        self.options = leftwards ? options.reversed() : options
        self.cell = cell
        selected = leftwards ? options.count - 1 : 0
        frame = CGRect(x: x, y: key.minY - 6 - height, width: total, height: height)
    }
    mutating func select(_ x: CGFloat) {
        selected = min(options.count - 1, max(0, Int(((x - frame.minX - 4) / cell).rounded(.down))))
    }
}

/// Turns touches into typing the way Apple's keyboard does: letters appear when a finger lifts, or
/// as soon as the next finger lands, so fast two-thumb typing keeps its order.
public struct KeyPad: Sendable {
    public static let doubleTap: TimeInterval = 0.35
    static let alternatesDelay: TimeInterval = 0.45

    private enum Role {
        case letter(Int)
        case space(TrackpadGesture)
        /// Whether something was typed while shift was held.
        case shift(used: Bool)
        /// Pressing 123 and sliding to a symbol types it and returns. The value is the key under the finger.
        case page(from: KeyboardPage, over: Int?)
        case enter, delete, dismiss, emoji, spent
    }

    /// What a finger that started on a letter has done since.
    private struct Stroke {
        var points: [CGPoint]
        var start: TimeInterval
        var keys: Set<Int>
        var length: CGFloat = 0
        var isSwipe = false
        var isPull = false
    }

    public private(set) var layout: KeyboardLayout
    /// Sliding over letters writes a word.
    public var swipes = false
    /// Pulling a letter down types its sign, as on an iPad. The value is the currency sign.
    public var pulls: String?
    private var strokes: [Int: Stroke] = [:]
    public private(set) var shift = ShiftState.off
    public private(set) var choices: KeyChoices?
    public private(set) var isTrackpad = false
    private var width: CGFloat
    private var choosing: Int?
    private var touches: [(id: Int, role: Role)] = []
    private var lastShiftTap: TimeInterval?
    // The person set shift, so the text around the cursor does not decide it until the next letter.
    private var manual = false
    private var typedSymbol = false
    private var make: @Sendable (KeyboardPage) -> KeyboardLayout

    public init(width: CGFloat, make: @escaping @Sendable (KeyboardPage) -> KeyboardLayout) {
        self.width = width
        self.make = make
        layout = make(.letters)
    }

    public mutating func resize(width: CGFloat, make: @escaping @Sendable (KeyboardPage) -> KeyboardLayout) {
        self.width = width
        self.make = make
        touches.removeAll()
        strokes.removeAll()
        choices = nil; choosing = nil; isTrackpad = false
        layout = make(layout.page)
    }

    public mutating func show(_ page: KeyboardPage) {
        guard layout.page != page else { return }
        layout = make(page)
        typedSymbol = false
    }

    /// Capitals suggested by the text before the cursor.
    public mutating func suggestCapital(_ capital: Bool) {
        guard shift != .locked, !manual, !shiftHeld else { return }
        shift = capital ? .on : .off
    }

    public var pressed: Set<Int> {
        Set(touches.flatMap { touch -> [Int] in
            switch touch.role {
            case .letter(let key): return strokes[touch.id]?.isSwipe == true ? [] : [key]
            case .page(_, let over): return over.map { [$0] } ?? []
            case .space: return indices(.space)
            case .enter: return indices(.enter)
            case .delete: return indices(.delete)
            case .dismiss: return indices(.dismiss)
            case .emoji: return indices(.emoji)
            case .shift: return indices(.shift)
            case .spent: return []
            }
        })
    }
    /// The key whose letter is shown enlarged: the latest one pressed.
    public var preview: Int? {
        // Large number keys are seen around the finger.
        guard choices == nil, layout.page != .digits else { return nil }
        for touch in touches.reversed() {
            if case .letter(let key) = touch.role { return strokes[touch.id]?.isSwipe == true ? nil : key }
            if case .page(_, let over?) = touch.role, case .character = layout.keys[over].kind { return over }
        }
        return nil
    }
    public func title(_ key: Int) -> String? {
        guard case .character(let value) = layout.keys[key].kind else { return nil }
        return capital(value)
    }
    private func capital(_ value: String) -> String {
        shift != .off && layout.page == .letters && value.count == 1 ? value.uppercased() : value
    }
    /// A field for numbers has no use for a degree sign.
    private func hasAlternates(_ value: String) -> Bool { layout.page != .digits && !KeyboardLayout.alternates(value).isEmpty }
    /// An iPad has two shift keys.
    private func indices(_ kind: KeyKind) -> [Int] { layout.keys.indices.filter { layout.keys[$0].kind == kind } }
    /// The finger's way over the letters, from the second letter on.
    public var trail: [CGPoint]? {
        for touch in touches { if let stroke = strokes[touch.id], stroke.isSwipe || (swipes && !stroke.isPull && stroke.keys.count > 1) { return stroke.points } }
        return nil
    }
    /// The sign a letter shows on an iPad, and whether it is being pulled down.
    public func sign(_ key: Int) -> (text: String, pulled: Bool)? {
        guard let pulls, layout.page == .letters, case .character(let value) = layout.keys[key].kind, let text = KeyboardLayout.pulled(value, currency: pulls) else { return nil }
        let pulled = touches.contains { touch in
            if case .letter(key) = touch.role { return strokes[touch.id]?.isPull == true } else { return false }
        }
        return (text, pulled)
    }
    private var shiftHeld: Bool { touches.contains { if case .shift = $0.role { return true } else { return false } } }

    // MARK: Touches
    public mutating func down(_ id: Int, _ point: CGPoint, _ time: TimeInterval) -> [KeyEffect] {
        guard let key = layout.key(at: point) else { return [] }
        if isTrackpad || choices != nil { touches.append((id, .spent)); return [] }
        var effects = commitPending()
        effects.append(.press)
        let kind = layout.keys[key].kind
        if kind != .shift { lastShiftTap = nil }
        switch kind {
        case .character(let value):
            touches.append((id, .letter(key)))
            if layout.page == .letters, swipes || pulls != nil { strokes[id] = Stroke(points: [point], start: time, keys: [key]) }
            if hasAlternates(value) { effects.append(.hold(touch: id, after: Self.alternatesDelay)) }
        case .space:
            var gesture = TrackpadGesture()
            _ = gesture.began(at: point, time: time)
            touches.append((id, .space(gesture)))
            effects.append(.hold(touch: id, after: TrackpadGesture.holdThreshold))
        case .enter: touches.append((id, .enter))
        case .dismiss: touches.append((id, .dismiss))
        case .emoji: touches.append((id, .emoji))
        case .delete:
            touches.append((id, .delete))
            effects.append(.delete(held: true))
        case .shift:
            touches.append((id, .shift(used: false)))
            if shift == .locked { shift = .off; lastShiftTap = nil }
            else if let last = lastShiftTap, time - last < Self.doubleTap { shift = .locked; lastShiftTap = nil }
            else { shift = shift == .on ? .off : .on; lastShiftTap = time }
            manual = true
        case .page(let page):
            let from = layout.page
            show(page)
            touches.append((id, .page(from: from, over: nil)))
        case .globe: break
        }
        return effects
    }

    public mutating func move(_ id: Int, _ point: CGPoint, _ time: TimeInterval) -> [KeyEffect] {
        guard let at = touches.firstIndex(where: { $0.id == id }) else { return [] }
        if choosing == id { choices?.select(point.x); return [] }
        switch touches[at].role {
        case .letter(let key):
            if follow(id, key, point) { return [] }
            guard let next = layout.key(at: point), next != key, case .character(let value) = layout.keys[next].kind else { return [] }
            touches[at].role = .letter(next)
            // With swipe typing, a finger on the next letter is on its way through a word.
            if swipes, strokes[id] != nil { return [] }
            return hasAlternates(value) ? [.hold(touch: id, after: Self.alternatesDelay)] : []
        case .space(var gesture):
            let output = gesture.moved(to: point, time: time)
            touches[at].role = .space(gesture)
            return track(output)
        case .page(let from, let over):
            guard let next = layout.key(at: point) else { return [] }
            var value: Int?
            if case .character = layout.keys[next].kind { value = next }
            if value != over { touches[at].role = .page(from: from, over: value) }
            return []
        default: return []
        }
    }

    public mutating func up(_ id: Int, _ point: CGPoint, _ time: TimeInterval) -> [KeyEffect] {
        guard let at = touches.firstIndex(where: { $0.id == id }) else { return [] }
        let role = touches[at].role
        if choosing == id, let choices {
            touches.remove(at: at)
            self.choices = nil; choosing = nil
            return type(choices.options[choices.selected])
        }
        switch role {
        case .letter(let key):
            _ = follow(id, key, point)
            if let effects = quickSwipe(id, key, point, time) { touches.remove(at: at); return effects }
            let effects = commit(at)
            touches.remove(at: at)
            return effects
        case .space(var gesture):
            let output = gesture.ended(at: point, time: time)
            touches.remove(at: at)
            return track(output)
        case .enter:
            touches.remove(at: at)
            return [.enter]
        case .dismiss:
            touches.remove(at: at)
            return [.dismiss]
        case .emoji:
            touches.remove(at: at)
            return [.emoji]
        case .delete:
            touches.remove(at: at)
            return [.deleteEnded]
        case .shift(let used):
            touches.remove(at: at)
            if used, shift != .locked { shift = .off; manual = false }
            return []
        case .page(let from, let over):
            touches.remove(at: at)
            guard let over, case .character(let value) = layout.keys[over].kind else { return [] }
            let effects = type(value)
            show(from)
            return effects
        case .spent:
            touches.remove(at: at)
            return []
        }
    }

    public mutating func cancel(_ id: Int) -> [KeyEffect] {
        guard let at = touches.firstIndex(where: { $0.id == id }) else { return [] }
        let role = touches.remove(at: at).role
        strokes[id] = nil
        if choosing == id { choices = nil; choosing = nil }
        switch role {
        case .delete: return [.deleteEnded]
        case .space(var gesture): return track(gesture.cancelled())
        default: return []
        }
    }

    /// The delay asked for with `.hold` has passed.
    public mutating func held(_ id: Int, key: Int?, _ time: TimeInterval) -> [KeyEffect] {
        guard let at = touches.firstIndex(where: { $0.id == id }) else { return [] }
        switch touches[at].role {
        case .letter(let current):
            // A finger that has moved on is writing, not waiting for accents.
            guard current == key, choices == nil, !isMoving(id), strokes[id]?.isPull != true, let title = title(current), case .character(let value) = layout.keys[current].kind else { return [] }
            var options = KeyboardLayout.alternates(value).map(capital)
            guard hasAlternates(value), !options.isEmpty else { return [] }
            options[0] = title
            choices = KeyChoices(options, over: layout.keys[current].frame, width: width)
            choosing = id
            strokes[id] = nil
            return [.tick]
        case .space(var gesture):
            let output = gesture.holdTimerFired(time: time)
            touches[at].role = .space(gesture)
            return track(output)
        default: return []
        }
    }
    /// A slow finger may still be on the first letter of a word when the accents are due.
    private func isMoving(_ id: Int) -> Bool {
        guard swipes, let stroke = strokes[id], let last = stroke.points.last else { return false }
        return stroke.isSwipe || stroke.keys.count > 1 || hypot(last.x - stroke.points[0].x, last.y - stroke.points[0].y) > layout.letterWidth * 0.3
    }
    public func letter(under id: Int) -> Int? {
        guard let touch = touches.first(where: { $0.id == id }), case .letter(let key) = touch.role else { return nil }
        return key
    }

    private mutating func track(_ output: TrackpadOutput) -> [KeyEffect] {
        switch output {
        case .none: return []
        case .typeSpace: return space()
        case .began: isTrackpad = true; return [.tick, .trackpad(true)]
        case .move(let steps, let lines): return [.move(steps: steps, lines: lines)]
        case .ended: isTrackpad = false; return [.trackpad(false)]
        }
    }

    private mutating func commitPending() -> [KeyEffect] {
        var effects: [KeyEffect] = []
        for at in touches.indices {
            switch touches[at].role {
            case .letter:
                effects += commit(at)
                touches[at].role = .spent
            case .space(var gesture):
                effects += track(gesture.commitPendingSpace())
                touches[at].role = .spent
            default: break
            }
        }
        return effects
    }
    /// Adds a point. True while the finger pulls a sign down or writes a word, so the key under it does not matter.
    private mutating func follow(_ id: Int, _ key: Int, _ point: CGPoint) -> Bool {
        guard var stroke = strokes[id], let last = stroke.points.last else { return false }
        defer { strokes[id] = stroke }
        stroke.length += hypot(point.x - last.x, point.y - last.y)
        if point != last { stroke.points.append(point) }
        if let over = layout.key(at: point), isLetter(over) { stroke.keys.insert(over) }
        if stroke.isSwipe { return true }
        let start = stroke.points[0], down = point.y - start.y, height = layout.keys[key].frame.height
        if pulls != nil, sign(key) != nil {
            // Straight down, and not much further than the next row.
            stroke.isPull = down > height * 0.35 && down < height * 1.5 && abs(point.x - start.x) < down * 0.6 && stroke.length < down * 1.4
            if stroke.isPull { return true }
        }
        // A finger that slips to the next key still types that key. A third key, or a long way, makes it a word.
        if swipes, isLetter(key), stroke.keys.count > 2 || stroke.length > layout.letterWidth * 2 { stroke.isSwipe = true }
        return stroke.isSwipe
    }
    private func isLetter(_ key: Int) -> Bool {
        if case .character(let value) = layout.keys[key].kind { return value.count == 1 && value.first!.isLetter } else { return false }
    }
    /// Words of two neighbouring letters, such as "we": a slide from the middle of one key to the middle of the next.
    private mutating func quickSwipe(_ id: Int, _ key: Int, _ point: CGPoint, _ time: TimeInterval) -> [KeyEffect]? {
        guard swipes, let stroke = strokes[id], !stroke.isSwipe, !stroke.isPull, stroke.keys.count == 2, time - stroke.start < 0.6,
              let first = layout.key(at: stroke.points[0]), let last = layout.key(at: point), first != last, isLetter(first), isLetter(last) else { return nil }
        for (place, key) in [(stroke.points[0], first), (point, last)] {
            let frame = layout.keys[key].frame
            guard abs(place.x - frame.midX) < frame.width * 0.4, abs(place.y - frame.midY) < frame.height * 0.4 else { return nil }
        }
        strokes[id] = nil
        let shift = shift, letter = title(last)
        typed()
        return [.swipe(points: stroke.points, shift: shift, orElse: letter)]
    }
    private mutating func commit(_ at: Int) -> [KeyEffect] {
        let stroke = strokes.removeValue(forKey: touches[at].id)
        if let stroke, stroke.isSwipe {
            let shift = shift
            typed()
            return [.swipe(points: stroke.points, shift: shift, orElse: nil)]
        }
        if let stroke, stroke.isPull, case .letter(let key) = touches[at].role, let sign = sign(key) { return type(sign.text) }
        guard case .letter(let key) = touches[at].role, let title = title(key) else { return [] }
        return type(title)
    }
    /// Shift has done its work, unless it is locked or still held.
    private mutating func typed() {
        if let held = touches.firstIndex(where: { if case .shift = $0.role { return true } else { return false } }) {
            touches[held].role = .shift(used: true)
        } else if layout.page == .letters, shift == .on { shift = .off }
        manual = false
    }
    private mutating func type(_ value: String) -> [KeyEffect] {
        typed()
        if layout.page != .letters {
            typedSymbol = true
            if value == "'" { show(.letters) }
        }
        return [.insert(value)]
    }
    private mutating func space() -> [KeyEffect] {
        manual = false
        if typedSymbol { show(.letters) }
        return [.space]
    }
}
