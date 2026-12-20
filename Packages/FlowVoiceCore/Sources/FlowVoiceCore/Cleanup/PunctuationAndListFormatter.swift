import Foundation

public struct SpokenPunctuationFormatter: Sendable {
    public init() {}

    public func apply(to text: String) -> String {
        var result = " \(text) "
        let replacements: [(String, String)] = [
            (" new paragraph ", "\n\n"),
            (" new line ", "\n"),
            (" next line ", "\n"),
            (" question mark ", "? "),
            (" exclamation point ", "! "),
            (" exclamation mark ", "! "),
            (" full stop ", ". "),
            (" period ", ". "),
            (" comma ", ", "),
            (" colon ", ": "),
            (" semicolon ", "; "),
            (" open quote ", " \""),
            (" close quote ", "\" "),
            (" dash ", " — ")
        ]
        for (spoken, symbol) in replacements {
            result = result.replacingOccurrences(of: spoken, with: symbol, options: .caseInsensitive)
        }
        result = result.replacingOccurrences(of: " +([,\\.\\?!:;])", with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: "([,\\.\\?!:;])(\\w)", with: "$1 $2", options: .regularExpression)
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

    private func formatSpokenOrdinals(_ text: String) -> String? {
        let pattern = #"(?i)\b(?:number\s+)?(first|second|third|fourth|fifth|sixth|1st|2nd|3rd|4th|5th|one|two|three|four|five)[,:]?\s+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard matches.count >= 2 else { return nil }

        var items: [String] = []
        for (index, match) in matches.enumerated() {
            let start = match.range.location + match.range.length
            let end = index + 1 < matches.count ? matches[index + 1].range.location : ns.length
            let item = ns.substring(with: NSRange(location: start, length: max(0, end - start)))
                .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            if !item.isEmpty {
                items.append(item)
            }
        }
        guard items.count >= 2 else { return nil }
        let prefixEnd = matches[0].range.location
        let prefix = ns.substring(to: prefixEnd).trimmingCharacters(in: .whitespacesAndNewlines)
        let list = items.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
        if prefix.isEmpty {
            return list
        }
        return prefix + "\n" + list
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
        var result = text.replacingOccurrences(of: "[.,;:]", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "!+", with: "", options: .regularExpression)
        return TextUtilities.collapseWhitespace(result)
    }
}
