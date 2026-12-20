import Foundation

public struct SelfCorrectionResolver: Sendable {
    public init() {}

    private let markers = [
        "scratch that",
        "no wait",
        "wait no",
        "i meant",
        "i mean",
        "make that",
        "or rather",
        "actually",
        "rather",
        "sorry",
        "correction",
        "wait"
    ]

    public func resolve(_ text: String) -> String {
        var working = text
            .replacingOccurrences(of: "…", with: "...")
            .replacingOccurrences(of: "\\.{2,}", with: "...", options: .regularExpression)

        var safety = 0
        while safety < 8, let resolved = resolveOnce(working), resolved != working {
            working = resolved
            safety += 1
        }
        return TextUtilities.collapseWhitespace(working)
    }

    private func resolveOnce(_ text: String) -> String? {
        let lowered = text.lowercased()
        var bestRange: Range<String.Index>?
        var bestMarker: String?

        for marker in markers {
            let pattern = "(?i)(?:[,.]{0,3}|\\s)+\\b\(TextUtilities.escapeRegex(marker))\\b[,:]?\\s*"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = text as NSString
                let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
                if let match = matches.last, let range = Range(match.range, in: text) {
                    if bestRange == nil || range.lowerBound > bestRange!.lowerBound {
                        bestRange = range
                        bestMarker = marker
                    }
                }
            }
        }

        guard let range = bestRange, let marker = bestMarker else { return nil }
        let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)

        if marker == "scratch that" {
            if right.isEmpty {
                return dropLastSentence(left)
            }
            return right
        }

        if left.isEmpty {
            return right.isEmpty ? text : right
        }
        if right.isEmpty {
            return left
        }

        if isFullRestatement(right) {
            return right
        }
        return splice(left: left, replacement: right)
    }

    private func isFullRestatement(_ text: String) -> Bool {
        let words = text.split { $0.isWhitespace }
        if words.count >= 5 { return true }
        let verbs = ["let's", "lets", "please", "send", "meet", "ship", "call", "email", "schedule", "i", "we", "you", "they"]
        let first = words.first.map { $0.lowercased().trimmingCharacters(in: .punctuationCharacters) } ?? ""
        return words.count >= 4 && verbs.contains(first)
    }

    private func splice(left: String, replacement: String) -> String {
        let leftTokens = tokenize(left)
        let replacementTokens = tokenize(replacement)
        guard !leftTokens.isEmpty else { return replacement }

        if replacementTokens.count == 1 || looksLikeSlotFill(replacement) {
            var tokens = leftTokens
            if let index = lastReplaceableIndex(in: tokens, replacement: replacement) {
                let trailingPunctuation = trailingPunctuation(of: tokens[index])
                tokens[index] = stripPunctuation(replacement) + trailingPunctuation
                if replacementTokens.count > 1 {
                    tokens.replaceSubrange(index...index, with: replacementTokens)
                }
                return tokens.joined(separator: " ")
            }
            if tokens.count >= 1 {
                tokens[tokens.count - 1] = replacement
                return tokens.joined(separator: " ")
            }
        }

        if replacementTokens.count <= 3, leftTokens.count >= replacementTokens.count {
            var tokens = leftTokens
            tokens.replaceSubrange((tokens.count - replacementTokens.count)..<tokens.count, with: replacementTokens)
            return tokens.joined(separator: " ")
        }

        return replacement
    }

    private func looksLikeSlotFill(_ text: String) -> Bool {
        let normalized = text.lowercased()
        if normalized.range(of: #"\d"#, options: .regularExpression) != nil { return true }
        let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday", "today", "tomorrow", "tonight"]
        if weekdays.contains(where: { normalized.contains($0) }) { return true }
        if normalized.contains("am") || normalized.contains("pm") { return true }
        return text.split(separator: " ").count <= 3
    }

    private func lastReplaceableIndex(in tokens: [String], replacement: String) -> Int? {
        for index in tokens.indices.reversed() {
            let token = stripPunctuation(tokens[index]).lowercased()
            if token.range(of: #"\d"#, options: .regularExpression) != nil { return index }
            if ["am", "pm"].contains(token) { return index }
            let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
            if weekdays.contains(token) { return index }
        }
        if replacement.split(separator: " ").count == 1 {
            return tokens.indices.last
        }
        return tokens.indices.last
    }

    private func dropLastSentence(_ text: String) -> String {
        let parts = text.components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count > 1 else { return "" }
        return parts.dropLast().joined(separator: ". ")
    }

    private func tokenize(_ text: String) -> [String] {
        text.split { $0.isWhitespace }.map(String.init)
    }

    private func stripPunctuation(_ token: String) -> String {
        token.trimmingCharacters(in: .punctuationCharacters)
    }

    private func trailingPunctuation(of token: String) -> String {
        var suffix = ""
        for character in token.reversed() {
            if character.isPunctuation {
                suffix.insert(character, at: suffix.startIndex)
            } else {
                break
            }
        }
        return suffix
    }
}
