import Foundation

/// Removes hesitations and discourse fillers. Phrases such as "you know" and "like" also carry
/// meaning, so they go only where a pause or the surrounding words show they are filler.
public struct FillerWordRemover: Sendable {
    public init() {}

    public func remove(from text: String) -> String {
        removePhrases(from: removeHesitations(from: text))
    }

    public func removeHesitations(from text: String) -> String {
        tidy(replace(text, [
            (#"(?i)(?<![\w'’-])(?:um+|uh huh|uh+|erm+|hmm+)(?![\w'’-])"#, " "),
            // "5 mm" is a measurement and capitals are initials.
            (#"(?<![\w'’-])(?<!\d )(?:[Ee]r|[Aa]h|[Mm]m+)(?![\w'’-])"#, " ")
        ]))
    }

    public func removePhrases(from text: String) -> String {
        tidy(replace(text, [
            (#"(?i)(^|[,;:.!?]\s*)(?:you know|i mean|kind of|sort of|like)\s*,"#, "$1"),
            (#"(?i)(?<=\bthink|\bwell|\bbut|\band)\s+you know(?=\s+(?:i|we|he|she|they|it|it's|that's|there's)\b)"#, ""),
            (#"(?i)(?<=\bis|\bare|\bwas|\bwere|\bit's|\bthat's|\bi'm|\bfeels|\blooks|\bseems|\bi)\s+(?:kind|sort) of(?=\s+(?!a\b|an\b|the\b)\w)"#, "")
        ]))
    }

    private func replace(_ text: String, _ rules: [(String, String)]) -> String {
        rules.reduce(text) { $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression) }
    }

    private func tidy(_ text: String) -> String {
        TextUtilities.collapseWhitespace(replace(text, [
            (#"[ \t]+,"#, ","), (#",[ \t]*,+"#, ","), (#"^[,\s]+"#, "")
        ]))
    }
}
