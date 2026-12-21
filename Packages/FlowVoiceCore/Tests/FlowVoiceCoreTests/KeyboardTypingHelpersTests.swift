import XCTest
@testable import FlowVoiceCore

final class KeyboardTypingHelpersTests: XCTestCase {
    // The package runs on macOS. Guard the extension's construction order here
    // because UIKit raises an exception before the keyboard controller can load.
    func testKeyboardRowAttachesKeysBeforeActivatingRelativeWidths() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let path = root.appendingPathComponent("FlowVoiceKeyboard/Sources/KeyboardViews.swift")
        let source = try String(contentsOf: path, encoding: .utf8)
        for key in ["toggle", "ret"] {
            let attachment = try XCTUnwrap(source.range(of: "row.addArrangedSubview(\(key))"))
            let width = try XCTUnwrap(source.range(of: "\(key).widthAnchor.constraint(equalTo: row.widthAnchor"))
            XCTAssertLessThan(attachment.lowerBound, width.lowerBound)
        }
        XCTAssertFalse(source.contains("UIImpactFeedbackGenerator"))
    }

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
