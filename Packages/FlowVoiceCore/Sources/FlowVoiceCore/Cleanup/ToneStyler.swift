import Foundation

public struct ToneStyler: Sendable {
    public init() {}

    private let contractions: [(String, String)] = [
        ("won't", "will not"),
        ("can't", "cannot"),
        ("n't", " not"),
        ("'re", " are"),
        ("'ve", " have"),
        ("'ll", " will"),
        ("'d", " would"),
        ("it's", "it is"),
        ("that's", "that is"),
        ("there's", "there is"),
        ("here's", "here is"),
        ("what's", "what is"),
        ("who's", "who is"),
        ("let's", "let us"),
        ("i'm", "I am")
    ]

    public func apply(to text: String, tone: ToneStyle, context: ContextPreset) -> String {
        let effectiveTone = context.impliedTone ?? tone
        var result = text

        switch effectiveTone {
        case .formal:
            result = expandContractions(result)
            result = formalizePhrases(result)
            if context == .email, !result.lowercased().hasPrefix("hi"), !result.lowercased().hasPrefix("hello"), !result.lowercased().hasPrefix("dear") {
                // Keep the dictated body intact; email preset only adjusts tone.
            }
        case .casual:
            break
        case .veryCasual:
            result = casualize(result)
        case .excited:
            result = energize(result)
        }
        return TextUtilities.collapseWhitespace(result)
    }

    private func expandContractions(_ text: String) -> String {
        var result = text
        for (contraction, expansion) in contractions {
            let pattern = "(?i)\\b\(TextUtilities.escapeRegex(contraction))\\b"
            result = result.replacingOccurrences(of: pattern, with: expansion, options: .regularExpression)
        }
        result = result.replacingOccurrences(of: "  +", with: " ", options: .regularExpression)
        result = result.replacingOccurrences(of: " not not", with: " not")
        return result
    }

    private func formalizePhrases(_ text: String) -> String {
        var result = text
        let replacements = [
            ("(?i)\\bgonna\\b", "going to"),
            ("(?i)\\bwanna\\b", "want to"),
            ("(?i)\\bgotta\\b", "have to"),
            ("(?i)\\bkinda\\b", "somewhat"),
            ("(?i)\\byeah\\b", "yes"),
            ("(?i)\\bhey\\b", "hello")
        ]
        for (pattern, replacement) in replacements {
            result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }
        return result
    }

    private func casualize(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "(?i)\\bgoing to\\b", with: "gonna", options: .regularExpression)
        result = result.replacingOccurrences(of: "(?i)\\bwant to\\b", with: "wanna", options: .regularExpression)
        return result
    }

    private func energize(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasSuffix(".") {
            result.removeLast()
            result.append("!")
        }
        return result
    }
}
