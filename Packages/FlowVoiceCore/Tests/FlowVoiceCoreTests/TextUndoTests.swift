import XCTest
@testable import FlowVoiceCore

final class TextUndoTests: XCTestCase {
    /// A field as a keyboard sees it: only part of the text, shown late, in some apps.
    private struct Field {
        var text: String
        var window = Int.max, line = false, late = 0, scalars = false
        private var stale: [String] = []
        init(_ text: String, window: Int = .max, line: Bool = false, late: Int = 0, scalars: Bool = false) {
            self.text = text; self.window = window; self.line = line; self.late = late; self.scalars = scalars
        }
        private var shown: String {
            let part = line ? String(text[(text.lastIndex(of: "\n").map(text.index(after:)) ?? text.startIndex)...]) : text
            return String(part.suffix(window))
        }
        mutating func look() -> String { stale.isEmpty ? shown : stale.removeFirst() }
        mutating func delete(_ count: Int) {
            stale = Array(repeating: shown, count: late)
            for _ in 0..<count where !text.isEmpty {
                if scalars { text.unicodeScalars.removeLast() } else { text.removeLast() }
            }
        }
    }

    private func undo(_ added: String, in field: Field) -> (String, TextUndo.Step) {
        var field = field, undo = TextUndo(added)
        for _ in 0..<2000 {
            let step = undo.next(before: field.look())
            switch step {
            case .delete(let count): field.delete(count)
            case .wait: continue
            case .done, .stopped: return (field.text, step)
            }
        }
        return (field.text, .wait)
    }

    private let texts = ["Hello there.", " and see you tomorrow", "First line\n\nSecond line\n- one\n- two",
                         "कल मिलते हैं, ठीक है? कि की क्या", "Done 👍🏽 👨‍👩‍👧 🇮🇳", "\n", "ha ha ha ha ha ha",
                         String(repeating: "A long dictation with many words. ", count: 40)]

    func testRemovesOnlyWhatWasAdded() {
        for before in ["", "Dear Asha, ", "Line above\n", "ha ha "] {
            for added in texts {
                for late in [0, 3] {
                    for scalars in [false, true] {
                        for window in [Int.max, 300, 40] {
                            let field = Field(before + added, window: window, late: late, scalars: scalars)
                            let (left, step) = undo(added, in: field)
                            XCTAssertEqual(step, .done, "\(added.prefix(20)) window \(window) late \(late) scalars \(scalars)")
                            XCTAssertEqual(left, before, "\(added.prefix(20)) window \(window) late \(late) scalars \(scalars)")
                        }
                    }
                }
            }
        }
    }

    func testRemovesLinesInAppsThatShowOneLine() {
        for added in texts where added != "\n" {
            let (left, step) = undo(added, in: Field("Above\n" + added, line: true, late: 1))
            XCTAssertEqual(step, .done, String(added.prefix(20)))
            XCTAssertEqual(left, "Above\n", String(added.prefix(20)))
        }
    }

    func testLeavesChangedTextAlone() {
        for text in ["Hello there. Bye", "Hello", "", "Something else"] {
            let (left, step) = undo("Hello there.", in: Field(text))
            XCTAssertEqual(step, .stopped(removed: false), text)
            XCTAssertEqual(left, text)
        }
    }

    func testStopsWhenTheCursorMovesHalfway() {
        var undo = TextUndo(String(repeating: "one two three. ", count: 20))
        guard case .delete = undo.next(before: String(repeating: "one two three. ", count: 20)) else { return XCTFail("no delete") }
        XCTAssertEqual(undo.next(before: "Another field"), .stopped(removed: true))
    }

    func testGivesUpInAFieldThatIgnoresDeletes() {
        var undo = TextUndo("Hello"), last = TextUndo.Step.wait
        for _ in 0..<40 { last = undo.next(before: "Hello"); if case .stopped = last { break } }
        XCTAssertEqual(last, .stopped(removed: false))
    }
}
