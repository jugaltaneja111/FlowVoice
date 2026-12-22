import Foundation

/// Turns spoken punctuation into symbols. The names are also ordinary nouns ("the notice period",
/// "a new line of business"), so a phrase with an article or similar word just before it is left alone.
public struct SpokenPunctuationFormatter: Sendable {
    public init() {}

    private static let symbols: [(String, String)] = [
        ("new paragraph", "\n\n"), ("new line", "\n"), ("next line", "\n"),
        ("question mark", "? "), ("exclamation point", "! "), ("exclamation mark", "! "),
        ("full stop", ". "), ("period", ". "), ("comma", ", "), ("colon", ": "), ("semicolon", "; "),
        ("open quote", " \""), ("close quote", "\" "), ("dash", " — ")
    ]
    private static let determiners = "a|an|the|this|that|these|those|each|every|any|no|one|per|my|our|your|his|her|its|their|of|for|in|with|without|by"
    private static let compounds = "notice|limitation|transition|grace|trial|time|tax|billing|holding|reporting|accounting|assessment|warranty|cooling|short|long|same|previous|last|next|current"
    private static let following = "of|is|was|are|were|has|had|ends|ended|starts|started|between|after|before|separated|cancer"

    public func apply(to text: String) -> String {
        var result = text
        for (spoken, symbol) in Self.symbols {
            let before = #"(?<!\b(?:"# + Self.determiners + #")\s)(?<!\b(?:"# + Self.determiners + #")\s\p{L}{1,14}\s)"#
                + (spoken == "period" ? #"(?<!\b(?:"# + Self.compounds + #")\s)"# : "")
            let pattern = "(?i)" + before + #"(?<![\w'’-])"# + spoken + #"(?![\w'’-])(?!\s+(?:"# + Self.following + #")\b)[ \t]*"#
            result = result.replacingOccurrences(of: pattern, with: symbol, options: .regularExpression)
        }
        // Spacing before a symbol only. Adding a space after one would split 45,000 and 10:30.
        result = result.replacingOccurrences(of: #"[ \t]+([,.?!:;])(?=\s|$)"#, with: "$1", options: .regularExpression)
        return TextUtilities.collapseWhitespace(result)
    }
}

public struct SpokenListFormatter: Sendable {
    public init() {}

    public func format(_ text: String) -> String {
        if let numbered = formatSpokenOrdinals(text) {
            return numbered
        }
        if let bullets = formatBulletCues(text) {
            return bullets
        }
        return text
    }

    private static let ordinals = ["first", "second", "third", "fourth", "fifth", "sixth"]
    private static let cardinals = ["one", "two", "three", "four", "five", "six"]
    /// "the first notice", "one of two": the cue describes something instead of starting an item.
    private static let describing: Set<String> = [
        "a", "an", "the", "this", "that", "his", "her", "my", "our", "your", "their", "its", "in", "on", "at", "of",
        "for", "by", "or", "to", "from", "is", "are", "was", "were", "every", "each", "per", "any", "no", "than", "has", "have"]

    private func formatSpokenOrdinals(_ text: String) -> String? {
        let pattern = #"(?i)(?<![\w-])(number\s+)?(first|second|third|fourth|fifth|sixth|1st|2nd|3rd|4th|5th|6th|one|two|three|four|five|six)(?![\w-])[,:]?\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        var cues: [NSRange] = []
        var cardinal: Bool?
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let word = ns.substring(with: match.range(at: 2)).lowercased()
            let isCardinal = Self.cardinals.contains(word)
            let position = Self.ordinals.firstIndex(of: word) ?? Self.cardinals.firstIndex(of: word)
                ?? ((word.first?.wholeNumberValue ?? 0) - 1)
            let before = ns.substring(to: match.range.location).trimmingCharacters(in: .whitespacesAndNewlines)
            let previous = before.split { $0.isWhitespace }.last?.lowercased() ?? ""
            let starts = before.isEmpty || before.last!.isPunctuation
            // Items must count up from the first. Anything else is normal prose.
            guard position == cues.count, cardinal == nil || cardinal == isCardinal,
                  !Self.describing.contains(previous),
                  !isCardinal || starts || match.range(at: 1).location != NSNotFound else { return nil }
            cardinal = isCardinal
            cues.append(match.range)
        }
        guard cues.count >= 2 else { return nil }

        var items: [String] = []
        for (index, cue) in cues.enumerated() {
            let start = cue.location + cue.length
            let end = index + 1 < cues.count ? cues[index + 1].location : ns.length
            let item = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ",.;:"))
            guard !item.isEmpty else { return nil }
            items.append(item)
        }
        let prefix = ns.substring(to: cues[0].location).trimmingCharacters(in: .whitespacesAndNewlines)
        let list = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        return prefix.isEmpty ? list : prefix + "\n" + list
    }

    private func formatBulletCues(_ text: String) -> String? {
        let pattern = #"(?i)\b(?:bullet(?: point)?|next item)[,:]?\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else { return nil }

        var items: [String] = []
        for (index, match) in matches.enumerated() {
            let start = match.range.location + match.range.length
            let end = index + 1 < matches.count ? matches[index + 1].range.location : ns.length
            let item = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !item.isEmpty {
                items.append(item)
            }
        }
        guard items.count >= 2 else { return nil }
        return items.map { "• \($0)" }.joined(separator: "\n")
    }
}

public struct SentencePunctuator: Sendable {
    public init() {}

    public func punctuate(_ text: String, tone: ToneStyle) -> String {
        var result = TextUtilities.collapseWhitespace(text)
        guard !result.isEmpty else { return result }

        switch tone {
        case .veryCasual:
            result = stripCasualPunctuation(result).lowercased()
        case .casual:
            result = TextUtilities.sentenceCase(result)
            result = stripTrailingPeriod(result)
        case .formal:
            result = applyFullPunctuation(result, terminator: ".")
        case .excited:
            result = applyFullPunctuation(result, terminator: "!")
        }
        return result
    }

    private func applyFullPunctuation(_ text: String, terminator: Character) -> String {
        var result = TextUtilities.sentenceCase(text)
        if let last = result.last, !".!?".contains(last), !result.contains("\n") {
            result.append(terminator)
        } else if result.contains("\n") {
            let lines = result.components(separatedBy: .newlines).map { line -> String in
                var value = line.trimmingCharacters(in: .whitespaces)
                guard !value.isEmpty else { return value }
                value = TextUtilities.sentenceCase(value)
                if let last = value.last, !".!?:".contains(last), !value.hasPrefix("•"), value.range(of: #"^\d+\."#, options: .regularExpression) == nil {
                    value.append(terminator)
                }
                return value
            }
            result = lines.joined(separator: "\n")
        }
        return result
    }

    private func stripTrailingPeriod(_ text: String) -> String {
        var result = text
        while result.hasSuffix(".") {
            result.removeLast()
        }
        if result.contains("\n") {
            result = result.components(separatedBy: .newlines).map { line in
                var value = line
                while value.hasSuffix(".") { value.removeLast() }
                return value
            }.joined(separator: "\n")
        }
        return result
    }

    private func stripCasualPunctuation(_ text: String) -> String {
        var result = text.replacingOccurrences(of: #"(?m)(?<!^\d)[.,;:]+(?=\s|$)"#, with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "!+", with: "", options: .regularExpression)
        return TextUtilities.collapseWhitespace(result)
    }
}
