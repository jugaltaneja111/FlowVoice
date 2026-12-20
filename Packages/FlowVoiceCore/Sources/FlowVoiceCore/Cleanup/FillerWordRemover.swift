import Foundation

public struct FillerWordRemover: Sendable {
    public var fillers: [String]

    public init(fillers: [String] = FillerWordRemover.defaultFillers) {
        self.fillers = fillers.sorted { $0.count > $1.count }
    }

    public static let defaultFillers = [
        "you know",
        "i mean",
        "kind of",
        "sort of",
        "uh huh",
        "um",
        "uh",
        "erm",
        "er",
        "ah",
        "hmm",
        "mm",
        "mmm"
    ]

    public func remove(from text: String) -> String {
        var result = text
        for filler in fillers {
            let pattern = "(?i)(?<![\\w'])\(TextUtilities.escapeRegex(filler))(?![\\w'])"
            result = result.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        result = removeFillerLike(from: result)
        result = result.replacingOccurrences(of: "\\s+,", with: ",", options: .regularExpression)
        result = result.replacingOccurrences(of: ",\\s*,+", with: ",", options: .regularExpression)
        result = result.replacingOccurrences(of: "^[,\\s]+", with: "", options: .regularExpression)
        return TextUtilities.collapseWhitespace(result)
    }

    /// Removes discourse-marker "like" while keeping the verb ("I like pizza").
    private func removeFillerLike(from text: String) -> String {
        var result = text
        let patterns = [
            "(?i)(^|[\\s,])like([\\s,]+)",
            "(?i)\\b(it's|it is|that's|that is|was|were|is|are|be)\\s+like\\b",
            "(?i),\\s*like\\s*,"
        ]
        result = result.replacingOccurrences(of: patterns[0], with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: patterns[1], with: "$1", options: .regularExpression)
        result = result.replacingOccurrences(of: patterns[2], with: ",", options: .regularExpression)
        return result
    }
}
