import Foundation

/// Fixes clear typing slips when a word is finished. It leaves names, Hindi in English letters and
/// anything it is unsure about alone.
public enum Autocorrect {
    private static let fixed = [
        "i": "I", "im": "I'm", "ive": "I've", "dont": "don't", "cant": "can't", "wont": "won't", "didnt": "didn't", "doesnt": "doesn't",
        "isnt": "isn't", "wasnt": "wasn't", "arent": "aren't", "couldnt": "couldn't", "wouldnt": "wouldn't", "shouldnt": "shouldn't",
        "havent": "haven't", "hasnt": "hasn't", "youre": "you're", "theyre": "they're", "thats": "that's", "whats": "what's",
        "teh": "the", "adn": "and", "taht": "that", "waht": "what", "thier": "their", "recieve": "receive", "becuase": "because"
    ]

    /// `guesses` are the system spell checker's, best first. `mine` holds the person's own words in lower case.
    public static func correction(for word: String, guesses: [String], mine: Set<String> = []) -> String? {
        let lower = word.lowercased()
        guard !mine.contains(lower) else { return nil }
        // Capitals inside a word are deliberate, as in iPhone or GST.
        guard word.dropFirst().allSatisfy({ !$0.isUppercase }) else { return nil }
        if let known = fixed[lower] { return cased(known, like: word) }
        guard word.count >= 4, word.allSatisfy({ $0.isASCII && $0.isLetter }), !isKnown(lower) else { return nil }
        // A capital inside a sentence is usually a name.
        guard word == lower else { return nil }
        let close = guesses.filter { guess in
            let g = guess.lowercased()
            return isCommon(g) && g.first == lower.first && oneSlip(lower, g)
        }
        // Two equally good answers mean that the word is not a clear slip.
        guard let best = close.first, guesses.first == best else { return nil }
        return best
    }

    static func isCommon(_ word: String) -> Bool { WordTable.value("e", word) == "1" }
    static func isKnown(_ word: String) -> Bool { WordTable.has("e", word) || WordTable.has("r", word) }

    private static func cased(_ value: String, like word: String) -> String {
        guard word.first?.isUppercase == true, let first = value.first else { return value }
        return first.uppercased() + value.dropFirst()
    }

    /// One letter added, dropped, replaced or swapped with its neighbour.
    static func oneSlip(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard x != y, abs(x.count - y.count) <= 1 else { return false }
        var start = 0
        while start < min(x.count, y.count), x[start] == y[start] { start += 1 }
        var end = 0
        while end < min(x.count, y.count) - start, x[x.count - 1 - end] == y[y.count - 1 - end] { end += 1 }
        let left = x[start..<(x.count - end)], right = y[start..<(y.count - end)]
        if left.count <= 1, right.count <= 1 { return true }
        return left.count == 2 && right.count == 2 && Array(left) == Array(right.reversed())
    }
}
