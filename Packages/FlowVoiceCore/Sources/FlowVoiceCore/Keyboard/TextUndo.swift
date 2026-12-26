import Foundation

/// Takes text that was just added back out of a field, one step at a time.
///
/// A keyboard sees only part of a long text, and an app can remove less than a whole letter
/// for one delete, as in Hindi. So each step looks at what is really there before the next.
public struct TextUndo {
    public enum Step: Equatable {
        case delete(Int)
        /// The app has not shown the last change yet.
        case wait
        case done
        /// The text is not there, or not as it was added. `removed` tells whether part of it is gone.
        case stopped(removed: Bool)
    }

    private typealias Letters = [Unicode.Scalar]
    private static let patience = 12, most = 60

    private var left: Letters
    private var removed = false
    private var last: (before: Letters, expected: Letters)?
    private var waits = 0

    public init(_ text: String) { left = Array(text.unicodeScalars) }

    /// `before` is the text before the cursor, as far as the app shows it.
    public mutating func next(before: String) -> Step {
        let now = Array(before.unicodeScalars)
        if let last {
            if now == last.before, !now.isEmpty || waits < 2 {
                waits += 1
                return waits > Self.patience ? .stopped(removed: removed) : .wait
            }
            settle(last, now)
            self.last = nil
            waits = 0
            removed = true
        }
        guard !left.isEmpty else { return .done }
        if now.isEmpty {
            // At the start of a line some apps show nothing, even with more text above it.
            guard removed, waits < Self.patience else { return .stopped(removed: removed) }
            waits += 1
            guard waits > 2, left.last == "\n" else { return .wait }
            return delete(1, of: 1, now)
        }
        let seen = min(now.count, left.count)
        guard now.suffix(seen) == left.suffix(seen) else { return .stopped(removed: removed) }
        let letters = Self.text(left.suffix(seen)).suffix(Self.most)
        return delete(letters.count, of: letters.unicodeScalars.count, now)
    }

    private mutating func delete(_ count: Int, of size: Int, _ now: Letters) -> Step {
        last = (now, Array(left.dropLast(size)))
        waits = 0
        return .delete(count)
    }

    /// Works out how much of the text the last delete removed.
    private mutating func settle(_ last: (before: Letters, expected: Letters), _ now: Letters) {
        let most = left.count - last.expected.count
        if last.before.starts(with: now) {
            left.removeLast(min(most, max(last.before.count - now.count, last.before.isEmpty ? most : 0)))
            return
        }
        // The visible part has moved up. Take the shortest rest that fits it.
        let above = last.before.dropLast(min(last.before.count, left.count))
        for count in last.expected.count...left.count {
            let whole = Array(above) + left.prefix(count)
            let seen = min(whole.count, now.count)
            if whole.suffix(seen) == now.suffix(seen) { left = Array(left.prefix(count)); return }
        }
        left = last.expected
    }

    private static func text(_ letters: ArraySlice<Unicode.Scalar>) -> String {
        var view = String.UnicodeScalarView()
        view.append(contentsOf: letters)
        return String(view)
    }
}
