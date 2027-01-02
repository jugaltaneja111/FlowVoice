import Foundation

/// "Scratch that" said as a dictation of its own takes out the one before it. Inside a dictation the words
/// are a correction (SelfCorrectionResolver).
/// The idea, also the limits on time and app, is from PitchFlow (MIT, github.com/pitchfloworg/pitchflow).
public enum ScratchThat {
    public static let words = "Scratch that"
    /// Counted from typing the dictation to the finished "scratch that", which takes some seconds itself.
    public static let window: TimeInterval = 60

    // TinyASR's Hindi model can write "scratch dad", or the words in Hindi letters.
    private static let pattern = #"(?i)^\W*(?:(?:um+|uh+|oh|no|okay|ok|sorry)\b\W*)*(?:scratch\W{1,2}(?:that|dat|dad)|स्क्रै[चट]\s*(?:दैट|डैट|देट|डेट|दट))\W*$"#

    public static func isCommand(_ text: String) -> Bool {
        text.count < 60 && text.range(of: pattern, options: .regularExpression) != nil
    }

    /// The last dictation that the keyboard typed.
    public struct Typed: Codable, Equatable, Sendable {
        /// Exactly as typed, with a space in front if one was added.
        public var text: String
        /// The selected text it took the place of.
        public var replaced: String?
        public var at: Date
        /// The app it was typed in, when iOS said so.
        public var app: String?
        public init(text: String, replaced: String? = nil, at: Date = Date(), app: String? = nil) {
            self.text = text; self.replaced = replaced; self.at = at; self.app = app
        }
    }

    /// Whether `before`, the text in front of the cursor, still ends in that dictation. An app can show only the last
    /// part of a long text, so a good piece of it is enough. A short piece could be something the person typed.
    public static func canRemove(_ typed: Typed?, app: String?, before: String, within window: TimeInterval = ScratchThat.window, now: Date = Date()) -> Bool {
        guard let typed, !typed.text.isEmpty, (0...window).contains(now.timeIntervalSince(typed.at)) else { return false }
        if let app, let other = typed.app, app != other { return false }
        let all = Array(typed.text.unicodeScalars), seen = Array(before.unicodeScalars)
        if seen.count >= all.count { return seen.suffix(all.count) == all[...] }
        return seen.count >= 20 && all.suffix(seen.count) == seen[...]
    }
}
