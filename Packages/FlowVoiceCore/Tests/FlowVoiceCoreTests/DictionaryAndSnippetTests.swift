import XCTest
@testable import FlowVoiceCore

final class DictionaryAndSnippetTests: XCTestCase {
    func testDictionaryReplacementIsCaseInsensitiveAndPreservesCanonicalSpelling() {
        let entries = [
            DictionaryEntryDTO(term: "FlowVoice", spokenForms: ["flow voice", "flo voice"]),
            DictionaryEntryDTO(term: "Jugal Taneja", spokenForms: ["jugal", "google taneja"])
        ]
        let corrector = DictionaryCorrector()
        let output = corrector.apply(to: "please ping jugal about flow voice", entries: entries)
        XCTAssertTrue(output.contains("Jugal Taneja"))
        XCTAssertTrue(output.contains("FlowVoice"))
    }

    func testDictionaryDTOCopiesSpokenFormsByValue() {
        let dto = DictionaryEntryDTO(term: "FlowVoice", spokenForms: ["flow voice"])
        var copied = dto.spokenForms
        copied.append("flo voice")
        XCTAssertEqual(dto.spokenForms, ["flow voice"])
        XCTAssertEqual(dto.allForms.contains("FlowVoice"), true)
    }

    func testDictionaryHintsIncludeCanonicalAndSpokenForms() {
        let entries = [DictionaryEntryDTO(term: "SCIM", spokenForms: ["skim"])]
        let hints = DictionaryCorrector().hints(from: entries)
        XCTAssertTrue(hints.contains("SCIM"))
        XCTAssertTrue(hints.contains("skim"))
    }

    func testCleanupAppliesDictionaryAfterFillers() {
        let engine = LocalCleanupEngine()
        let result = engine.cleanup(
            CleanupRequest(
                rawText: "um ask jugal about the rollout",
                tone: .casual,
                dictionary: [DictionaryEntryDTO(term: "Jugal", spokenForms: ["jugal"])]
            )
        )
        XCTAssertTrue(result.text.contains("Jugal"))
        XCTAssertFalse(result.text.lowercased().hasPrefix("um"))
    }

    func testSnippetExpandsStandaloneTrigger() {
        let snippet = VoiceSnippetDTO(
            triggerPhrase: "my email",
            templateText: "jugal@example.com"
        )
        let result = LocalCleanupEngine().cleanup(
            CleanupRequest(rawText: "my email", tone: .casual, snippets: [snippet])
        )
        XCTAssertEqual(result.text, "jugal@example.com")
        XCTAssertEqual(result.expandedSnippetIDs, [snippet.id])
    }

    func testSnippetExpandsInlineTrigger() {
        let snippet = VoiceSnippetDTO(
            triggerPhrase: "my calendar",
            templateText: "https://cal.example.com/jugal"
        )
        let expansion = SnippetExpander().expand("please use my calendar for booking", snippets: [snippet])
        XCTAssertTrue(expansion.text.contains("https://cal.example.com/jugal"))
        XCTAssertEqual(expansion.expandedIDs, [snippet.id])
    }

    func testSavedSnippetArrivesExactlyAsWritten() {
        let text = "Um, we very very much mean it.\n\n\nCosts $50  or \\1, flow voice actually."
        let snippet = VoiceSnippetDTO(triggerPhrase: "my terms", templateText: text)
        let entry = DictionaryEntryDTO(term: "FlowVoice", spokenForms: ["flow voice"])
        let engine = LocalCleanupEngine()
        for tone in ToneStyle.allCases {
            let request = CleanupRequest(rawText: "um please send my terms to to flow voice", tone: tone, dictionary: [entry], snippets: [snippet])
            let local = engine.cleanup(request)
            XCTAssertTrue(local.text.contains(text), "\(tone): \(local.text)")
            XCTAssertTrue(local.text.lowercased().contains("please send") && local.text.contains(text + " to FlowVoice"))
            XCTAssertEqual(local.expandedSnippetIDs, [snippet.id])
            let post = engine.deterministicPostPass("Please send my terms to flow voice.", request: request)
            XCTAssertEqual(post.text, "Please send \(text) to FlowVoice.")
            XCTAssertEqual(post.expandedSnippetIDs, [snippet.id])
            // An AI service may have put the text in already.
            XCTAssertEqual(engine.deterministicPostPass("um send \(text) to flow voice.", request: request).text, "send \(text) to FlowVoice.")
        }
        XCTAssertEqual(engine.cleanup(CleanupRequest(rawText: "my terms", tone: .casual, dictionary: [entry], snippets: [snippet])).text, text)
        XCTAssertTrue(SnippetExpander().expand("send my terms today", snippets: [snippet]).text.contains("$50"))
    }

    func testSnippetHoldingItsOwnTriggerIsNotExpandedTwice() {
        let snippet = VoiceSnippetDTO(triggerPhrase: "my email", templateText: "my email is a@example.com")
        let request = CleanupRequest(rawText: "note my email thanks", tone: .casual, snippets: [snippet])
        let once = LocalCleanupEngine().deterministicPostPass("Note my email thanks", request: request)
        XCTAssertEqual(once.text, "Note my email is a@example.com thanks")
        let again = LocalCleanupEngine().cleanup(CleanupRequest(rawText: once.text, tone: .casual, snippets: [snippet]))
        XCTAssertEqual(again.text, once.text)
        let start = LocalCleanupEngine().cleanup(CleanupRequest(rawText: "my email is a@example.com and thanks", tone: .casual, snippets: [snippet]))
        XCTAssertEqual(start.text, "my email is a@example.com and thanks")
    }

    func testInsertPrefixAlsoExpandsSnippet() {
        let snippet = VoiceSnippetDTO(triggerPhrase: "office address", templateText: "1 Market St, San Francisco")
        let expansion = SnippetExpander().expand("insert office address", snippets: [snippet])
        XCTAssertEqual(expansion.text, "1 Market St, San Francisco")
    }
}
