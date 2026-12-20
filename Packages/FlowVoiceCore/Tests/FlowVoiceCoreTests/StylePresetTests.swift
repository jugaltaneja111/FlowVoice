import XCTest
@testable import FlowVoiceCore

final class StylePresetTests: XCTestCase {
    private let engine = LocalCleanupEngine()
    private let sample = "hey are you free for lunch tomorrow let's do 12 if that works for you"

    func testFourWisprStylePresetsArePresent() {
        XCTAssertEqual(ToneStyle.allCases.map(\.displayName), ["Formal.", "Casual", "very casual", "Excited!"])
        XCTAssertEqual(ToneStyle.formal.subtitle, "Caps + Punctuation")
        XCTAssertEqual(ToneStyle.casual.subtitle, "Caps + Less punctuation")
        XCTAssertEqual(ToneStyle.veryCasual.subtitle, "no caps, no punctuation")
        XCTAssertEqual(ToneStyle.excited.subtitle, "Caps + Punctuation")
    }

    func testFormalUsesCapsAndPunctuation() {
        let result = engine.cleanup(CleanupRequest(rawText: sample, tone: .formal))
        XCTAssertTrue(result.text.first?.isUppercase == true)
        XCTAssertTrue(result.text.hasSuffix("."))
    }

    func testCasualUsesCapsAndLessPunctuation() {
        let result = engine.cleanup(CleanupRequest(rawText: "see you later", tone: .casual))
        XCTAssertEqual(result.text, "See you later")
        XCTAssertFalse(result.text.hasSuffix("."))
    }

    func testVeryCasualDropsCapsAndPunctuation() {
        let result = engine.cleanup(CleanupRequest(rawText: "See you later.", tone: .veryCasual))
        XCTAssertEqual(result.text, "see you later")
    }

    func testExcitedUsesCapsAndExclamation() {
        let result = engine.cleanup(CleanupRequest(rawText: "see you later", tone: .excited))
        XCTAssertTrue(result.text.first?.isUppercase == true)
        XCTAssertTrue(result.text.hasSuffix("!"))
    }

    func testCleanupPromptsIncludeStyleRules() {
        for tone in ToneStyle.allCases {
            let prompt = CleanupPromptBuilder.instructions(
                for: CleanupRequest(rawText: sample, tone: tone),
                tone: tone
            )
            XCTAssertTrue(prompt.contains(tone.cleanupInstruction))
        }
    }
}
