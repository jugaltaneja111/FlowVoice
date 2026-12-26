import Foundation

enum TextUtilities {
    static func collapseWhitespace(_ text: String) -> String {
        let collapsed = text.replacingOccurrences(
            of: "[ \\t]+",
            with: " ",
            options: .regularExpression
        )
        let lines = collapsed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        return lines.joined(separator: "\n")
            .replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func wordCount(_ text: String) -> Int {
        text.split { $0.isWhitespace || $0.isNewline }.count
    }

    static func sentenceCase(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var result = ""
        var capitalizeNext = true
        var ended = false
        for character in text {
            if character.isWhitespace {
                // Only a break after the mark ends a sentence, so 4.5 and example.com stay as they are.
                if ended || character.isNewline { capitalizeNext = true }
                ended = false
            } else if ".!?".contains(character) {
                ended = true
            } else if !"\"'”’)".contains(character) {
                ended = false
            }
            // A saved snippet held aside (KeptSnippets) starts the sentence as it was written.
            if let scalar = character.unicodeScalars.first, (0xE000...0xF8FF).contains(scalar.value) { capitalizeNext = false }
            if capitalizeNext, character.isLetter {
                result.append(contentsOf: String(character).uppercased())
                capitalizeNext = false
            } else {
                result.append(character)
            }
        }
        return result
    }

    static func normalizedPhrase(_ text: String) -> String {
        text.lowercased()
            .replacingOccurrences(of: "[^a-z0-9\\s]", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func autoTitle(from text: String, fallback: String = "Voice Note") -> String {
        let cleaned = collapseWhitespace(text)
        guard !cleaned.isEmpty else { return fallback }
        let firstLine = cleaned.components(separatedBy: .newlines).first ?? cleaned
        let words = firstLine.split(separator: " ")
        let clipped = words.prefix(8).joined(separator: " ")
        if clipped.count > 48 {
            return String(clipped.prefix(45)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return clipped
    }

    static func escapeRegex(_ text: String) -> String {
        NSRegularExpression.escapedPattern(for: text)
    }
}
