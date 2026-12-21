import XCTest
@testable import FlowVoiceCore

final class CleanupPipelineTests: XCTestCase {
    private let engine = LocalCleanupEngine()

    func testLegacyWritingDefaultsAndPersistence() throws {
        var settings = try JSONDecoder().decode(FlowVoiceSettings.self, from: Data("{}".utf8))
        XCTAssertEqual(settings.writingMode, .natural)
        XCTAssertFalse(settings.voiceCommands)
        settings.writingMode = .hinglish
        settings.voiceCommands = true
        let copy = try JSONDecoder().decode(FlowVoiceSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(copy.voiceCommands)
        XCTAssertEqual(copy.writingMode, .hinglish)
    }

    func testFlowCommandsAreExplicit() {
        for enabled in [true, false] {
            let plan = WritingPlan("Flow, professional: send 500 by Friday.", mode: .natural,
                                   commands: enabled, tone: .casual, context: .none)
            XCTAssertEqual(plan.mode, enabled ? .professional : .natural)
            XCTAssertEqual(plan.text, enabled ? "send 500 by Friday." : "Flow, professional: send 500 by Friday.")
        }
        let untouched = WritingPlan("Flow new line", mode: .verbatim, commands: true, tone: .formal, context: .none)
        XCTAssertNil(untouched.commandResult)
        XCTAssertEqual(untouched.finish("changed"), "Flow new line")
    }

    func testFormattingIsInsertedOnce() {
        var snapshot = DictationSessionSnapshot()
        snapshot.phase = .completed
        for (phrase, output) in [("Flow new paragraph.", "\n\n"), ("flow new line", "\n"), ("Flow bullet", "• ")] {
            let plan = WritingPlan(phrase, mode: .natural, commands: true, tone: .casual, context: .none)
            snapshot.finalText = plan.commandResult ?? ""
            let decision = KeyboardTranscriptInsertion.decide(snapshot: snapshot, lastInsertedSession: nil, documentContextBeforeInput: "existing")
            XCTAssertEqual(decision.text, output)
            XCTAssertFalse(KeyboardTranscriptInsertion.decide(snapshot: snapshot, lastInsertedSession: snapshot.sessionID, documentContextBeforeInput: "").shouldInsert)
        }
    }

    func testMixedScriptAndWritingStyles() {
        func render(_ text: String, _ mode: WritingMode) -> String {
            WritingPlan(text, mode: mode, commands: false, tone: .casual, context: .none).finish(text)
        }
        XCTAssertEqual(render("GST कल तक भेज देना", .hinglish), "GST kal tak bhej dena")
        XCTAssertEqual(render("Pay ₹500 at this point in time", .concise), "Pay ₹500 now")
        XCTAssertEqual(render("Send the file.", .email), "Hello,\n\nSend the file.")
    }

    func testCorrectionSuggestionExtractsOnlyEditedPhrase() {
        let pair = CorrectionPair(before: "Please use you din here", after: "Please use UDIN here")
        XCTAssertEqual(pair?.spoken, "you din")
        XCTAssertEqual(pair?.preferred, "UDIN")
        XCTAssertNil(CorrectionPair(before: "Pay 200", after: "Pay 300"))
        XCTAssertNil(CorrectionPair(before: "Same", after: "Same"))
        XCTAssertNil(CorrectionPair(before: "Just append", after: "Just append this"))
    }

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
        XCTAssertEqual(result.text, "Let's meet at 6pm")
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
