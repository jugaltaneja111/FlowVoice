import XCTest
@testable import FlowVoiceCore

final class CleanupPipelineTests: XCTestCase {
    private let engine = LocalCleanupEngine()

    func testRemovesFillerWords() {
        let result = engine.cleanup(
            CleanupRequest(rawText: "um so uh I think you know we should ship", tone: .casual)
        )
        let lowered = result.text.lowercased()
        XCTAssertFalse(lowered.contains(" um"))
        XCTAssertFalse(lowered.hasPrefix("um"))
        XCTAssertFalse(lowered.contains(" uh"))
        XCTAssertFalse(lowered.contains("you know"))
        XCTAssertTrue(lowered.contains("ship"))
    }

    func testResolvesSelfCorrectionToLaterTime() {
        let result = engine.cleanup(
            CleanupRequest(rawText: "let's meet at 5... actually 6pm", tone: .casual)
        )
        XCTAssertEqual(result.text, "Let's meet at 6pm.")
    }

    func testResolvesIMeanCorrection() {
        let resolver = SelfCorrectionResolver()
        let resolved = resolver.resolve("send it to John I mean Jane")
        XCTAssertTrue(resolved.lowercased().contains("jane"))
        XCTAssertFalse(resolved.lowercased().contains("john"))
    }

    func testRemovesStuttersAndRepetitions() {
        let result = engine.cleanup(
            CleanupRequest(rawText: "I I I think the the meeting is ready", tone: .casual)
        )
        XCTAssertFalse(result.text.lowercased().contains("i i"))
        XCTAssertFalse(result.text.lowercased().contains("the the"))
        XCTAssertTrue(result.text.lowercased().contains("i think"))
    }

    func testFormatsNumberedLists() {
        let formatter = SpokenListFormatter()
        let formatted = formatter.format("first buy milk second call Sam third send the deck")
        XCTAssertTrue(formatted.contains("1. buy milk"))
        XCTAssertTrue(formatted.contains("2. call Sam"))
        XCTAssertTrue(formatted.contains("3. send the deck"))
    }

    func testFormalToneExpandsContractions() {
        let result = engine.cleanup(
            CleanupRequest(rawText: "I can't make it today", tone: .formal)
        )
        XCTAssertTrue(result.text.lowercased().contains("cannot"))
    }

    func testVeryCasualToneDropsTerminalPeriod() {
        let result = engine.cleanup(
            CleanupRequest(rawText: "see you later", tone: .veryCasual)
        )
        XCTAssertFalse(result.text.hasSuffix("."))
    }

    func testSpokenPunctuation() {
        let formatter = SpokenPunctuationFormatter()
        let formatted = formatter.apply(to: "hello comma world period")
        XCTAssertTrue(formatted.contains("hello, world."))
    }

    func testLanguageCatalogHasMoreThanOneHundredLanguages() {
        XCTAssertGreaterThanOrEqual(LanguageCatalog.all.count, 100)
        XCTAssertEqual(LanguageCatalog.whisperCode(for: "es-MX"), "es")
    }
}
