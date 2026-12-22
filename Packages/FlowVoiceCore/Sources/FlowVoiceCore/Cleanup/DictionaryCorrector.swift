import Foundation

public struct DictionaryCorrector: Sendable {
    public init() {}

    public func hints(from entries: [DictionaryEntryDTO]) -> [String] {
        var seen = Set<String>()
        var hints: [String] = []
        for entry in entries {
            for form in entry.allForms {
                let key = form.lowercased()
                if seen.insert(key).inserted {
                    hints.append(form)
                }
            }
        }
        return hints
    }

    public func apply(to text: String, entries: [DictionaryEntryDTO]) -> String {
        guard !entries.isEmpty else { return text }
        var result = text
        let replacements = entries.flatMap { entry -> [(String, String)] in
            entry.allForms.map { ($0, entry.term) }
        }
        .sorted { $0.0.count > $1.0.count }

        for (form, canonical) in replacements {
            let pattern = "(?i)(?<![\\w])\(TextUtilities.escapeRegex(form))(?![\\w])"
            result = result.replacingOccurrences(of: pattern, with: NSRegularExpression.escapedTemplate(for: canonical), options: .regularExpression)
        }
        return result
    }
}
