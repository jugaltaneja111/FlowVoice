import Foundation

public struct StutterRemover: Sendable {
    public init() {}

    public func remove(from text: String) -> String {
        var result = text
        // Repeated words: "I I I think" -> "I think"
        result = result.replacingOccurrences(
            of: #"(?i)\b([\w']+)(?:\s+\1\b)+"#,
            with: "$1",
            options: .regularExpression
        )
        // Syllable stutters: "b-b-but" / "th-the"
        result = result.replacingOccurrences(
            of: #"(?i)\b(?:\w{1,3}-){1,4}(\w+)\b"#,
            with: "$1",
            options: .regularExpression
        )
        return TextUtilities.collapseWhitespace(result)
    }
}
