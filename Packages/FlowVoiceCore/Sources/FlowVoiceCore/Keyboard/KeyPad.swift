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

    public private(set) var layout: KeyboardLayout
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
        Set(touches.compactMap { touch -> Int? in
            switch touch.role {
            case .letter(let key): return key
            case .page(_, let over): return over
            case .space: return index(.space)
            case .enter: return index(.enter)
            case .delete: return index(.delete)
            case .dismiss: return index(.dismiss)
            case .emoji: return index(.emoji)
            case .shift: return index(.shift)
            case .spent: return nil
            }
        })
    }
    /// The key whose letter is shown enlarged: the latest one pressed.
    public var preview: Int? {
        guard choices == nil else { return nil }
        for touch in touches.reversed() {
            if case .letter(let key) = touch.role { return key }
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
    private func index(_ kind: KeyKind) -> Int? { layout.keys.firstIndex { $0.kind == kind } }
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
            if !KeyboardLayout.alternates(value).isEmpty { effects.append(.hold(touch: id, after: Self.alternatesDelay)) }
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
            guard let next = layout.key(at: point), next != key, case .character(let value) = layout.keys[next].kind else { return [] }
            touches[at].role = .letter(next)
            return KeyboardLayout.alternates(value).isEmpty ? [] : [.hold(touch: id, after: Self.alternatesDelay)]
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
        case .letter:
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
            guard current == key, choices == nil, let title = title(current), case .character(let value) = layout.keys[current].kind else { return [] }
            var options = KeyboardLayout.alternates(value).map(capital)
            guard !options.isEmpty else { return [] }
            options[0] = title
            choices = KeyChoices(options, over: layout.keys[current].frame, width: width)
            choosing = id
            return [.tick]
        case .space(var gesture):
            let output = gesture.holdTimerFired(time: time)
            touches[at].role = .space(gesture)
            return track(output)
        default: return []
        }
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
    private mutating func commit(_ at: Int) -> [KeyEffect] {
        guard case .letter(let key) = touches[at].role, let title = title(key) else { return [] }
        return type(title)
    }
    private mutating func type(_ value: String) -> [KeyEffect] {
        if let held = touches.firstIndex(where: { if case .shift = $0.role { return true } else { return false } }) {
            touches[held].role = .shift(used: true)
        } else if layout.page == .letters, shift == .on { shift = .off }
        manual = false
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
