import Foundation

/// Resolves spoken self-corrections such as "at 5, actually 6pm".
///
/// The marker words are also ordinary words ("I am sorry for the delay"), so a marker alone is never
/// enough. Text is replaced only when what follows clearly stands in for the words right before the
/// marker, and never beyond the current sentence. When in doubt, the dictation is left as spoken.
public struct SelfCorrectionResolver: Sendable {
    public init() {}

    private enum Slot { case number, day }

    // Longest first, so "no wait" is read before "wait".
    private static let markers = ["scratch that", "no wait", "wait no", "make that", "or rather", "i meant",
                                  "i mean", "correction", "actually", "rather", "sorry", "wait"]
    /// Phrases that announce a correction when a pause precedes them.
    private static let explicit: Set<String> = ["no wait", "wait no", "make that", "or rather", "i meant"]
    /// Everyday words that need a pause on both sides.
    private static let needsPauses: Set<String> = ["wait", "rather", "correction"]
    private static let takesName: Set<String> = ["no wait", "wait no", "make that", "or rather", "i meant", "i mean", "sorry"]
    private static let days: Set<String> = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
                                            "today", "tomorrow", "tonight"]
    private static let numbers: Set<String> = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine",
                                               "ten", "eleven", "twelve"]
    private static let units: Set<String> = ["am", "pm", "a.m", "p.m", "percent", "%", "rupees", "lakh", "lakhs", "crore",
                                             "crores", "thousand", "hundred", "minutes", "hours", "days"]
    /// A replacement may be followed by one of these. Anything else means a new clause started.
    private static let connectors: Set<String> = ["and", "to", "for", "in", "at", "on", "by", "with", "from", "or",
                                                  "so", "but", "because", "please", "instead"]
    private static let commandLeads: Set<String> = ["to", "please", "can", "could", "you", "we", "i", "don't", "just",
                                                    "should", "let's", "not", "must"]
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?i)(?<![\p{L}\p{N}'’])(?:"# + markers.joined(separator: "|").replacingOccurrences(of: " ", with: #",?\s+"#)
            + #")(?![\p{L}\p{N}'’])"#)

    public func resolve(_ text: String) -> String {
        var working = text
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "\\.{2,}", with: "...", options: .regularExpression)
        for _ in 0..<8 {
            guard let next = resolveOnce(working), next != working else { break }
            working = next
        }
        return TextUtilities.collapseWhitespace(working)
    }

    private func resolveOnce(_ text: String) -> String? {
        let matches = Self.pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            guard let range = Range(match.range, in: text) else { continue }
            let marker = text[range].lowercased().replacingOccurrences(of: ",", with: "")
                .split { $0.isWhitespace }.joined(separator: " ")
            let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let result = marker == "scratch that" ? scratch(left: left, right: right)
                : replace(marker: marker, left: left, right: right)
            if let result { return result }
        }
        return nil
    }

    private func scratch(left: String, right: String) -> String? {
        let last = words(left).last.map(bare)
        if let last, Self.commandLeads.contains(last) { return nil }
        let (kept, _) = splitLastSentence(left)
        let rest = right.drop { $0.isPunctuation || $0.isWhitespace }
        return [kept, String(rest)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func replace(marker: String, left: String, right: String) -> String? {
        let pauseBefore = left.last.map(isPause) ?? false
        let pauseAfter = right.first.map(isPause) ?? false
        if Self.needsPauses.contains(marker), !(pauseBefore && pauseAfter) { return nil }
        // A finished sentence before the marker is not being corrected.
        if left.range(of: #"(?<!\.)[.!?।]$"#, options: .regularExpression) != nil { return nil }

        let (kept, sentence) = splitLastSentence(left)
        var scope = words(sentence)
        let following = words(String(right.drop { isPause($0) || $0.isWhitespace }))
        guard !scope.isEmpty, !following.isEmpty else { return nil }

        func finish(_ replacement: [String], _ rest: [String]) -> String {
            ([kept] + scope + replacement + rest).filter { !$0.isEmpty }.joined(separator: " ")
        }

        // Same kind of value on both sides: "5 pm, actually 6 pm" or "Monday, sorry, Tuesday".
        if let kind = slot(following[0]) {
            let length = slotLength(following, at: 0)
            let start = scope.count - (scope.count > 1 && Self.units.contains(bare(scope[scope.count - 1])) ? 2 : 1)
            guard slot(scope[start]) == kind, endsClause(following, after: length) else { return nil }
            scope.removeSubrange(start...)
            return finish(Array(following[..<length]), Array(following[length...]))
        }

        // One name for another: "John, sorry, Jane". The first word of a sentence is capitalised anyway.
        if Self.takesName.contains(marker), scope.count > 1, isName(scope[scope.count - 1]), isName(following[0]),
           endsClause(following, after: 1) {
            scope.removeLast()
            return finish([following[0]], Array(following.dropFirst()))
        }

        guard Self.explicit.contains(marker), pauseBefore else { return nil }
        let clause = (following.firstIndex { $0.last.map { ".,!?;:।".contains($0) } ?? false } ?? following.count - 1) + 1
        // The speaker starts the sentence again: "send it to John, no wait, send it to Jane".
        if clause >= 4, let start = scope.lastIndex(where: { bare($0) == bare(following[0]) }) {
            scope.removeSubrange(start...)
            return finish(following, [])
        }
        if clause <= 3, scope.count > clause {
            scope.removeLast(clause)
            return finish(Array(following[..<clause]), Array(following[clause...]))
        }
        return nil
    }

    private func slot(_ word: String) -> Slot? {
        let value = bare(word)
        if value.first?.isNumber == true || Self.numbers.contains(value) { return .number }
        if value.count > 1, "₹$€£".contains(value.first!), value.contains(where: \.isNumber) { return .number }
        return Self.days.contains(value) ? .day : nil
    }

    private func slotLength(_ tokens: [String], at index: Int) -> Int {
        guard slot(tokens[index]) == .number, !endsWithPause(tokens[index]), index + 1 < tokens.count,
              Self.units.contains(bare(tokens[index + 1])) else { return 1 }
        return 2
    }

    private func endsClause(_ tokens: [String], after length: Int) -> Bool {
        length >= tokens.count || endsWithPause(tokens[length - 1]) || Self.connectors.contains(bare(tokens[length]))
    }

    private func isName(_ word: String) -> Bool {
        let value = word.trimmingCharacters(in: .punctuationCharacters)
        return value.count > 1 && value.first?.isUppercase == true && !value.contains("'") && !value.contains("’")
    }

    private func isPause(_ character: Character) -> Bool { ".,;:!?—–-।".contains(character) }
    private func endsWithPause(_ word: String) -> Bool { word.last.map(isPause) ?? false }
    private func words(_ text: String) -> [String] { text.split { $0.isWhitespace }.map(String.init) }
    private func bare(_ word: String) -> String { word.lowercased().trimmingCharacters(in: .punctuationCharacters) }

    /// Splits off the sentence in progress. An ellipsis is a pause, not an ending.
    private func splitLastSentence(_ text: String) -> (kept: String, sentence: String) {
        guard let regex = try? NSRegularExpression(pattern: #"(?<!\.)[.!?।]\s+(?=\S)|\n+(?=\S)"#),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range, in: text) else { return ("", text) }
        return (String(text[..<range.upperBound]).trimmingCharacters(in: .whitespacesAndNewlines),
                String(text[range.upperBound...]))
    }
}
