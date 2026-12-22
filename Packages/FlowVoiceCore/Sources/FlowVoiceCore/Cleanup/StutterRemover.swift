import Foundation

/// Removes repeated starts such as "the the" and "b-b-but". Numbers, dates, hyphenated words and
/// deliberate doubling ("very very", "बहुत बहुत") are kept.
public struct StutterRemover: Sendable {
    public init() {}

    private static let small = "i|the|a|an|to|of|in|and|we|it|is|for|on|at|my|you|he|she|they|this|but|or|so|if|was|with|be"

    public func remove(from text: String) -> String {
        var result = text
        for (pattern, replacement) in [
            // "I I I think", "the the meeting"
            (#"(?i)(?<![\w'’-])("# + Self.small + #")(?:\s+\1(?![\w'’-]))+"#, "$1"),
            // Any word three or more times in a row
            (#"(?i)(?<![\w'’-])(\p{L}[\p{L}\p{M}'’]*)(?:\s+\1(?![\w'’-])){2,}"#, "$1"),
            // "b-b-but"
            (#"(?i)(?<![\w'’-])(\p{L}{1,3})-(?:\1-)+(?=\1)"#, ""),
            // "th-the"
            (#"(?i)(?<![\w'’-])(\p{L}{1,3})-(?=\1)(?=(?:"# + Self.small + #")(?![\w'’-]))"#, "")
        ] {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return TextUtilities.collapseWhitespace(result)
    }
}
