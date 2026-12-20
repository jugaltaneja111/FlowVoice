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

    func testInsertPrefixAlsoExpandsSnippet() {
        let snippet = VoiceSnippetDTO(triggerPhrase: "office address", templateText: "1 Market St, San Francisco")
        let expansion = SnippetExpander().expand("insert office address", snippets: [snippet])
        XCTAssertEqual(expansion.text, "1 Market St, San Francisco")
    }
}
