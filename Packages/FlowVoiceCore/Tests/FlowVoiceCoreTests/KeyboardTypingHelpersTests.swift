import XCTest
@testable import FlowVoiceCore

final class KeyboardTypingHelpersTests: XCTestCase {
    func testAutoCapAtStartAndAfterSentence() {
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: nil))
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: ""))
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Hello. "))
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Wait! "))
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Really? "))
        XCTAssertTrue(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Line\n"))
        XCTAssertFalse(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Hello "))
        XCTAssertFalse(KeyboardTypingHelpers.shouldAutoCapitalize(before: "Hello"))
    }

    func testDoubleSpacePeriodAfterWord() {
        XCTAssertTrue(KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: "Hello "))
        XCTAssertFalse(KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: "Hello"))
        XCTAssertFalse(KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: "Hello. "))
        XCTAssertFalse(KeyboardTypingHelpers.shouldInsertDoubleSpacePeriod(before: " "))
    }

    func testCurrentWordAndSuggestionReplacement() {
        XCTAssertEqual(KeyboardTypingHelpers.currentWord(before: "Hello yo"), "yo")
        XCTAssertEqual(KeyboardTypingHelpers.currentWord(before: "Hello "), "")
        XCTAssertEqual(KeyboardTypingHelpers.applyingSuggestion("you're", to: "I think yo"), "I think you're")
        let replacement = KeyboardTypingHelpers.replacementForSuggestion("you", currentWord: "yo")
        XCTAssertEqual(replacement.deleteCount, 2)
        XCTAssertEqual(replacement.insert, "you")
    }

    func testSuggestionSlotsAndWordDelete() {
        XCTAssertEqual(
            KeyboardTypingHelpers.paddedSuggestions(["you", "your", "yours"], currentWord: "yo"),
            ["yo", "you", "your"]
        )
        XCTAssertTrue(KeyboardTypingHelpers.shouldAccelerateWordDelete(holdDuration: 0.61))
        XCTAssertFalse(KeyboardTypingHelpers.shouldAccelerateWordDelete(holdDuration: 0.4))
        XCTAssertEqual(KeyboardTypingHelpers.wordDeleteCount(before: "Hello how "), 4)
        XCTAssertEqual(KeyboardTypingHelpers.wordDeleteCount(before: "Hello"), 5)
    }
}
