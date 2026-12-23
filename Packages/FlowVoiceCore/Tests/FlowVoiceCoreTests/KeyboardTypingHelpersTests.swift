import XCTest
@testable import FlowVoiceCore

final class KeyboardTypingHelpersTests: XCTestCase {
    // The package runs on macOS, so the extension's own source is read here.
    func testKeysAreNotBuiltFromConstraintsAndVibrationIsOffByDefault() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let folder = root.appendingPathComponent("FlowVoiceKeyboard/Sources")
        // Relative key widths once made UIKit stop the keyboard before it could load. Frames cannot.
        let pad = try String(contentsOf: folder.appendingPathComponent("KeyboardPadView.swift"), encoding: .utf8)
        XCTAssertFalse(pad.contains("NSLayoutConstraint") || pad.contains("Anchor.constraint"))
        let views = try String(contentsOf: folder.appendingPathComponent("KeyboardViews.swift"), encoding: .utf8)
        XCTAssertTrue(views.contains("hapticsOn: Bool { AppGroupConstants.sharedDefaults.bool(forKey: \"keyboard.haptics\") }"))
        XCTAssertEqual(views.components(separatedBy: "impactOccurred").count, views.components(separatedBy: "if hapticsOn { impact.impactOccurred").count)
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
