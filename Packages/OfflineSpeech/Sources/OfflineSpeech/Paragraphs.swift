import Foundation
import TinyASR

/// Breaks a long text into paragraphs with TinyASR's own small model, which is part of the app. It works on the
/// finished text, whichever engine heard it.
public enum Paragraphs {
    /// Shorter texts stay as they are.
    static let least = 300

    /// `language` is a code such as "hi". Lines that are there already are kept, and only white space changes.
    public static func add(to text: String, language: String?) -> String {
        guard text.count >= least else { return text }
        return text.components(separatedBy: "\n").map { line in
            guard line.count >= least, let broken = flowvoice_breaks(line, language ?? "en") else { return line }
            defer { flowvoice_breaks_free(broken) }
            let result = String(cString: broken)
            return bare(result) == bare(line) ? result : line
        }.joined(separator: "\n")
    }

    private static func bare(_ text: String) -> String { text.filter { !$0.isWhitespace } }
}
