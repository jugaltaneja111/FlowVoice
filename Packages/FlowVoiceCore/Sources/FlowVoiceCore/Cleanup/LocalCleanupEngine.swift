import Foundation

public struct LocalCleanupEngine: Sendable {
    private let fillers = FillerWordRemover()
    private let corrections = SelfCorrectionResolver()
    private let stutters = StutterRemover()
    private let spokenPunctuation = SpokenPunctuationFormatter()
    private let lists = SpokenListFormatter()
    private let punctuator = SentencePunctuator()
    private let toneStyler = ToneStyler()
    private let dictionary = DictionaryCorrector()
    private let snippets = SnippetExpander()

    public init() {}

    public func cleanup(_ request: CleanupRequest) -> CleanupResult {
        var text = request.rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            return CleanupResult(text: "", engine: .onDevice)
        }

        let snippetFirst = snippets.expand(text, snippets: request.snippets)
        if isStandaloneSnippet(original: text, expansion: snippetFirst, snippets: request.snippets) {
            return CleanupResult(text: snippetFirst.text, engine: .onDevice, expandedSnippetIDs: snippetFirst.expandedIDs)
        }

        var kept = KeptSnippets()
        text = kept.hideWritten(in: text, snippets: request.snippets)
        text = spokenPunctuation.apply(to: text)
        text = fillers.removeHesitations(from: text)
        text = corrections.resolve(text)
        text = fillers.removePhrases(from: text)
        text = stutters.remove(from: text)
        text = kept.hideTriggers(in: text, snippets: request.snippets)
        text = dictionary.apply(to: text, entries: request.dictionary)
        text = lists.format(text)
        text = toneStyler.apply(to: text, tone: request.tone, context: request.context)
        let effectiveTone = request.context.impliedTone ?? request.tone
        if kept.expandedIDs.isEmpty {
            text = punctuator.punctuate(text, tone: effectiveTone)
        }
        text = dictionary.apply(to: text, entries: request.dictionary)
        return CleanupResult(text: kept.restore(text), engine: .onDevice, expandedSnippetIDs: kept.expandedIDs)
    }

    private func isStandaloneSnippet(
        original: String,
        expansion: SnippetExpansion,
        snippets: [VoiceSnippetDTO]
    ) -> Bool {
        guard !expansion.expandedIDs.isEmpty else { return false }
        let normalized = TextUtilities.normalizedPhrase(original)
        return snippets.contains { snippet in
            guard expansion.expandedIDs.contains(snippet.id) else { return false }
            let trigger = TextUtilities.normalizedPhrase(snippet.triggerPhrase)
            return normalized == trigger
                || normalized == "insert \(trigger)"
                || normalized == "snippet \(trigger)"
        }
    }

    public func deterministicPostPass(_ text: String, request: CleanupRequest) -> CleanupResult {
        var kept = KeptSnippets()
        var working = kept.hideWritten(in: text, snippets: request.snippets)
        working = kept.hideTriggers(in: working, snippets: request.snippets)
        working = dictionary.apply(to: working, entries: request.dictionary)
        working = fillers.removeHesitations(from: working)
        working = corrections.resolve(working)
        working = fillers.removePhrases(from: working)
        working = stutters.remove(from: working)
        working = dictionary.apply(to: working, entries: request.dictionary)
        return CleanupResult(text: kept.restore(TextUtilities.collapseWhitespace(working)), engine: .cloud, expandedSnippetIDs: kept.expandedIDs)
    }
}
