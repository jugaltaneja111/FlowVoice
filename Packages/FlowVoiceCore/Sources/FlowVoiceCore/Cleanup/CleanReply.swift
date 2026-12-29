import Foundation

/// A language model sometimes answers a dictation, or refuses it, instead of tidying it.
/// Such a reply must never take the place of what the person said. Windows/Text/CleanReply.cs has the same rules.
public enum CleanReply {
    /// What a model says about itself or the task, which people rarely dictate.
    private static let talk = #"\bsorry,? (?:but )?i (?:cant|cannot|am unable)|\bi (?:cant|cannot|am unable to|wont) (?:help|assist|comply|fulfill)|\bno (?:\w+ )?(?:text|dictation|transcript|content) (?:text )?(?:was|is|has been) (?:provided|supplied|given|included)|\b(?:provide|supply|share|paste) (?:me )?(?:with )?the (?:\w+ )?(?:text|dictation|transcript)|\bas an ai\b|\byoud like me to (?:edit|revise|clean|tidy|rewrite)|\bi dont have (?:access to|the ability)"#

    private static func plain(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "").replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "im sorry", with: "sorry").replacingOccurrences(of: "im unable", with: "i am unable")
    }
    private static func talks(_ text: String) -> Bool { plain(text).range(of: talk, options: .regularExpression) != nil }
    private static func words(_ text: String) -> [Substring] {
        plain(EnglishLetters.convert(text)).split { !($0.isLetter || $0.isNumber) }
    }
    /// The part of the reply that comes from the dictation, from 0 to 1. Other endings of a word count too.
    private static func shared(_ said: [Substring], _ reply: [Substring]) -> Double {
        let known = Set(said.map { $0.prefix(3) })
        return reply.isEmpty ? 0 : Double(reply.filter { known.contains($0.prefix(3)) }.count) / Double(reply.count)
    }

    /// The model talks about itself or the task, and the text did not.
    public static func isRefusal(_ text: String, reply: String) -> Bool {
        talks(reply) && !talks(text) && shared(words(text), words(reply)) < 0.75
    }

    /// `added` is text the person asked for beyond their words, such as a saved snippet.
    /// `sameWords` is false when the reply may be in another language.
    public static func isEdit(_ dictation: String, reply: String, added: String = "", sameWords: Bool = true) -> Bool {
        let said = words(dictation) + words(added), got = words(reply)
        if got.isEmpty { return said.isEmpty }
        if isRefusal(dictation + "\n" + added, reply: reply) { return false }
        guard sameWords else { return true }
        return Double(got.count) <= Double(said.count) * 1.6 + 12 && (got.count < 4 || shared(said, got) >= 0.3)
    }

    static func isEdit(_ request: CleanupRequest, reply: String) -> Bool {
        let spoken = TextUtilities.normalizedPhrase(request.rawText)
        let snippets = request.snippets.filter { spoken.contains(TextUtilities.normalizedPhrase($0.triggerPhrase)) }.map(\.templateText)
        // Writing preferences may ask for another language.
        let sameWords = request.localInstructions.range(of: "translat|english|hindi|hinglish|language", options: [.regularExpression, .caseInsensitive]) == nil
        return isEdit(request.rawText, reply: reply, added: snippets.joined(separator: "\n"), sameWords: sameWords)
    }
}
