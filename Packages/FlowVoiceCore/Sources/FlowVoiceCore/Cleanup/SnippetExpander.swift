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

        let ordered = snippets.sorted { $0.triggerPhrase.count > $1.triggerPhrase.count }
        var result = text
        var expanded: [UUID] = []
        let whole = TextUtilities.normalizedPhrase(text)

        for snippet in ordered {
            let trigger = TextUtilities.normalizedPhrase(snippet.triggerPhrase)
            guard !trigger.isEmpty else { continue }
            if whole == trigger || whole == "insert \(trigger)" || whole == "snippet \(trigger)" {
                return SnippetExpansion(text: snippet.templateText, expandedIDs: [snippet.id])
            }
        }

        for snippet in ordered {
            let trigger = snippet.triggerPhrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trigger.isEmpty else { continue }
            let pattern = "(?i)(?<![\\w])(?:insert\\s+|snippet\\s+)?\(TextUtilities.escapeRegex(trigger))(?![\\w])"
            if result.range(of: pattern, options: .regularExpression) != nil {
                result = result.replacingOccurrences(of: pattern, with: snippet.templateText, options: .regularExpression)
                expanded.append(snippet.id)
            }
        }

        return SnippetExpansion(text: TextUtilities.collapseWhitespace(result), expandedIDs: expanded)
    }
}
