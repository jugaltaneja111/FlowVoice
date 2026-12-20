import Foundation

public enum KeyboardTypingHelpers {
    public static let autoCapTerminators: Set<Character> = [".", "!", "?"]

    /// Capitalize at the start of a document, after `. `, `! `, `? `, or a newline.
    public static func shouldAutoCapitalize(before context: String?) -> Bool {
        guard let context, !context.isEmpty else { return true }
        if context.last?.isNewline == true { return true }
        let trimmed = context.trimmingCharacters(in: .whitespaces)
        guard let last = trimmed.last else { return true }
        if last.isNewline { return true }
        guard autoCapTerminators.contains(last) else { return false }
        // Require a space (or end) after the terminator so "U.S" does not auto-cap mid-token.
        if context.last?.isWhitespace == true { return true }
        return context.hasSuffix(". ") || context.hasSuffix("! ") || context.hasSuffix("? ")
    }

    /// Two spaces after a word become `. `.
    public static func shouldInsertDoubleSpacePeriod(before context: String?) -> Bool {
        guard let context, context.hasSuffix(" ") else { return false }
        let withoutTrailingSpace = String(context.dropLast())
        guard let last = withoutTrailingSpace.last else { return false }
        if last.isWhitespace || last.isNewline { return false }
        if autoCapTerminators.contains(last) { return false }
        return last.isLetter || last.isNumber
    }

    public static func currentWord(before context: String?) -> String {
        guard let context, !context.isEmpty else { return "" }
        var word = ""
        for character in context.reversed() {
            if character.isLetter || character.isNumber || character == "'" || character == "’" {
                word.insert(character, at: word.startIndex)
            } else {
                break
            }
        }
        return word
    }

    public static func replacementForSuggestion(_ suggestion: String, currentWord: String) -> (deleteCount: Int, insert: String) {
        (currentWord.count, suggestion)
    }

    public static func applyingSuggestion(_ suggestion: String, to context: String) -> String {
        let word = currentWord(before: context)
        let prefix = String(context.dropLast(word.count))
        return prefix + suggestion
    }

    /// After holding backspace, delete a whole word once the press lasts longer than 0.6s.
    public static func shouldAccelerateWordDelete(holdDuration: TimeInterval) -> Bool {
        holdDuration > 0.6
    }

    public static func wordDeleteCount(before context: String?) -> Int {
        guard let context, !context.isEmpty else { return 1 }
        var count = 0
        var sawWord = false
        for character in context.reversed() {
            if character.isWhitespace || character.isNewline {
                if sawWord { break }
                count += 1
            } else {
                sawWord = true
                count += 1
            }
        }
        return max(count, 1)
    }

    public static func paddedSuggestions(_ suggestions: [String], currentWord: String) -> [String] {
        var slots: [String] = []
        let trimmedWord = currentWord.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedWord.isEmpty {
            slots.append(trimmedWord)
        }
        for suggestion in suggestions {
            let value = suggestion.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            if slots.contains(where: { $0.caseInsensitiveCompare(value) == .orderedSame }) { continue }
            slots.append(value)
            if slots.count == 3 { break }
        }
        while slots.count < 3 {
            slots.append("")
        }
        return Array(slots.prefix(3))
    }
}
