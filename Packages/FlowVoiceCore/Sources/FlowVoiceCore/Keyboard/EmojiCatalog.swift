import Foundation

public struct Emoji: Equatable, Sendable {
    public let text: String
    public let name: String
    public let hasTones: Bool
    /// Newer than iOS 17.0, so an older iPhone may be unable to draw it.
    public let isNew: Bool
    let words: String
}

public enum EmojiCatalog {
    public static let titles = ["Smileys & People", "Animals & Nature", "Food & Drink", "Activity", "Travel & Places", "Objects", "Symbols", "Flags"]

    /// In the order of the titles.
    public static func load() -> [[Emoji]] {
        EmojiData.groups.map { group in
            group.split(separator: "\n").compactMap { line in
                let parts = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard parts.count == 4 else { return nil }
                return Emoji(text: String(parts[0]), name: String(parts[2]), hasTones: parts[1].contains("t"), isNew: parts[1].contains("n"),
                             words: String(parts[2] + " " + parts[3]).lowercased())
            }
        }
    }

    /// Every word of the query must begin a word of the emoji. Names come before other matches, and short names before long ones.
    public static func search(_ query: String, in emoji: [Emoji], limit: Int = 40) -> [Emoji] {
        let wanted = query.lowercased().split { !$0.isLetter && !$0.isNumber }
        guard !wanted.isEmpty else { return [] }
        let scored = emoji.enumerated().compactMap { index, item -> (Int, Int, Int, Emoji)? in
            let words = item.words.split { !$0.isLetter && !$0.isNumber }
            guard wanted.allSatisfy({ part in words.contains { $0.hasPrefix(part) } }) else { return nil }
            let name = item.name.lowercased().split { !$0.isLetter && !$0.isNumber }
            let whole = wanted.allSatisfy { words.contains($0) }
            let score = name == wanted ? 0 : wanted.allSatisfy({ name.contains($0) }) ? 1 : whole ? 2 : wanted.allSatisfy({ part in name.contains { $0.hasPrefix(part) } }) ? 3 : 4
            return (score, item.name.count, index, item)
        }
        return scored.sorted { ($0.0, $0.1, $0.2) < ($1.0, $1.1, $1.2) }.prefix(limit).map(\.3)
    }

    /// Latest first, without repeats.
    public static func recents(_ old: [String], adding text: String, limit: Int = 32) -> [String] {
        Array(([text] + old.filter { $0 != text }).prefix(limit))
    }
}
