import Foundation

public struct SnippetExpansion: Sendable, Equatable {
    public var text: String
    public var expandedIDs: [UUID]

    public init(text: String, expandedIDs: [UUID]) {
        self.text = text
        self.expandedIDs = expandedIDs
    }
}

public struct SnippetExpander: Sendable {
    public init() {}

    public func expand(_ text: String, snippets: [VoiceSnippetDTO]) -> SnippetExpansion {
        guard !snippets.isEmpty else {
            return SnippetExpansion(text: text, expandedIDs: [])
        }

        let whole = TextUtilities.normalizedPhrase(text)
        for snippet in KeptSnippets.longestFirst(snippets) {
            let trigger = TextUtilities.normalizedPhrase(snippet.triggerPhrase)
            guard !trigger.isEmpty else { continue }
            if whole == trigger || whole == "insert \(trigger)" || whole == "snippet \(trigger)" {
                return SnippetExpansion(text: snippet.templateText, expandedIDs: [snippet.id])
            }
        }

        var kept = KeptSnippets()
        let result = kept.hideTriggers(in: text, snippets: snippets)
        return SnippetExpansion(text: kept.restore(TextUtilities.collapseWhitespace(result)), expandedIDs: kept.expandedIDs)
    }
}

/// Holds saved text aside while the words around it are tidied, so a snippet arrives exactly as it was saved.
/// Each piece is replaced by one private character, which no cleanup rule treats as a word.
struct KeptSnippets {
    private(set) var expandedIDs: [UUID] = []
    private var pieces: [String] = []
    private static let first: UInt32 = 0xE000, limit = 6_000

    static func longestFirst(_ snippets: [VoiceSnippetDTO]) -> [VoiceSnippetDTO] {
        snippets.sorted { $0.triggerPhrase.count > $1.triggerPhrase.count }
    }

    /// Snippets that are already written out, by an AI service or an earlier pass. Text no longer than its
    /// trigger is left alone: it may be part of a trigger.
    mutating func hideWritten(in text: String, snippets: [VoiceSnippetDTO]) -> String {
        var result = text
        for snippet in snippets.sorted(by: { $0.templateText.count > $1.templateText.count }) {
            let written = snippet.templateText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard written.count > snippet.triggerPhrase.count, result.contains(written) else { continue }
            _ = hide(TextUtilities.escapeRegex(written), as: written, in: &result)
        }
        return result
    }

    mutating func hideTriggers(in text: String, snippets: [VoiceSnippetDTO]) -> String {
        var result = text
        for snippet in Self.longestFirst(snippets) {
            let trigger = snippet.triggerPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty else { continue }
            if hide("(?i)(?:insert\\s+|snippet\\s+)?" + TextUtilities.escapeRegex(trigger), as: snippet.templateText, in: &result) {
                expandedIDs.append(snippet.id)
            }
        }
        return result
    }

    func restore(_ text: String) -> String {
        guard !pieces.isEmpty else { return text }
        var result = ""
        for scalar in text.unicodeScalars {
            let index = Int(scalar.value) - Int(Self.first)
            if pieces.indices.contains(index) { result += pieces[index] } else { result.unicodeScalars.append(scalar) }
        }
        return result
    }

    private mutating func hide(_ pattern: String, as piece: String, in text: inout String) -> Bool {
        guard pieces.count < Self.limit, let mark = Unicode.Scalar(Self.first + UInt32(pieces.count)) else { return false }
        let changed = text.replacingOccurrences(of: "(?<![\\w])(?:" + pattern + ")(?![\\w])", with: String(Character(mark)), options: .regularExpression)
        guard changed != text else { return false }
        text = changed
        pieces.append(piece)
        return true
    }
}
