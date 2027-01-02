import Foundation

/// Decides when a finished dictation may be typed, and whether it arrived in the text box. iOS drops text that a
/// keyboard sends while it is off the screen or not yet connected to a text box, and says nothing about it.
public enum DictationDelivery {
    /// After this long the person may be somewhere else, so they are asked first.
    public static let fresh: TimeInterval = 120
    /// A text box that never announces itself is typed into after this long.
    public static let patience: TimeInterval = 2

    public enum Step: Equatable, Sendable {
        /// Nothing to type.
        case nothing
        /// Not now: it stays in the shared store for the keyboard that is on the screen.
        case wait
        case type
        /// Old, so a button offers it.
        case offer
    }

    public static func next(_ snapshot: DictationSessionSnapshot, typed: UUID?, onScreen: Bool, connected: Bool,
                            waited: TimeInterval, now: Date = Date()) -> Step {
        guard KeyboardTranscriptInsertion.decide(snapshot: snapshot, lastInsertedSession: typed, documentContextBeforeInput: nil).shouldInsert else { return .nothing }
        guard onScreen else { return .wait }
        if now.timeIntervalSince(snapshot.updatedAt) > fresh { return .offer }
        return connected || waited >= patience ? .type : .wait
    }

    /// What an app lets the keyboard see of its text box.
    public struct Look: Equatable, Sendable {
        public var before: String?, after: String?, selected: String?
        public var hasText: Bool
        public init(before: String?, after: String?, selected: String?, hasText: Bool) {
            self.before = before; self.after = after; self.selected = selected; self.hasText = hasText
        }
    }

    public enum Arrival: String, Equatable, Sendable {
        case arrived
        /// The app shows its text, and the dictation is not in it.
        case missing
        /// The app shows nothing either way.
        case unknown
    }

    /// Compares the text box from just before typing with how it looks some moments later.
    public static func arrival(of text: String, from old: Look, to new: Look) -> Arrival {
        // Apps add or drop spaces and line breaks, and show only the last part of a long text.
        func bare(_ text: String?) -> String { (text ?? "").filter { !$0.isWhitespace && !$0.isNewline } }
        let end = String(bare(text).suffix(12)), before = bare(new.before)
        if new != old { return end.isEmpty || before.hasSuffix(end) || before != bare(old.before) || new.hasText != old.hasText ? .arrived : .unknown }
        // Nothing has changed. The same words may have been there already, at the edge of what the app shows.
        if !end.isEmpty, before.hasSuffix(end) { return .unknown }
        // An app that has text but shows none tells nothing.
        if before.isEmpty, bare(new.after).isEmpty, new.hasText { return .unknown }
        return .missing
    }
}

/// How the last dictation reached the text box, for Diagnostics in the app. It never holds what was said.
public struct DeliveryReport: Equatable, Sendable {
    public static let key = "keyboard.delivery"
    public var arrival: DictationDelivery.Arrival
    /// From the finished text to typing it.
    public var waited: TimeInterval
    /// The keyboard was connected to a text box, as far as iOS said.
    public var connected: Bool
    /// Keyboards of this app that iOS keeps, this one included.
    public var keyboards: Int
    public init(arrival: DictationDelivery.Arrival, waited: TimeInterval, connected: Bool, keyboards: Int) {
        self.arrival = arrival; self.waited = waited; self.connected = connected; self.keyboards = keyboards
    }
    public func line(at time: Date = Date(), in zone: TimeZone = .current) -> String {
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_GB")
        clock.timeZone = zone
        clock.dateFormat = "d MMM HH:mm"
        let result: String
        switch arrival {
        case .arrived: result = "Arrived"
        case .missing: result = "Did not arrive"
        case .unknown: result = "App doesn’t say"
        }
        return "\(result) · \(clock.string(from: time)) · after \(Int(waited.rounded())) s · \(connected ? "connected" : "not connected") · keyboards \(keyboards)"
    }
}
