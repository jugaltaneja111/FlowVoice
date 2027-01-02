import XCTest
@testable import FlowVoiceCore

final class ScratchThatTests: XCTestCase {
    func testOnlyTheWordsAloneAreACommand() {
        for text in ["Scratch that.", "scratch that", "Um, scratch that!", "No, no, scratch that.", "Scratch, that.", "Scratch dad.", "Um, scratch dad.", "स्क्रैच दैट।", "स्क्रैच दैट"] {
            XCTAssertTrue(ScratchThat.isCommand(text), text)
        }
        for text in ["Scratch that, send it on Monday.", "Please scratch that.", "Delete that.", "Never mind.", "Scratch", "", "Scratch dad's car", "Scratch land.", "scratch that itch",
                     "I scratched that", "Scratch that. Scratch this."] {
            XCTAssertFalse(ScratchThat.isCommand(text), text)
        }
    }

    func testTheWordsReachTheKeyboardUnchangedExceptInVerbatim() async {
        for mode in WritingMode.allCases {
            let plan = WritingPlan("Scratch that.", mode: mode, commands: false, englishLetters: true, tone: .formal, context: .none)
            let text = await plan.cleanLocally(dictionary: [], snippets: [], language: "en-IN")
            XCTAssertEqual(text, mode == .verbatim ? "Scratch that." : ScratchThat.words)
        }
        let inside = WritingPlan("Meet at five. Scratch that. Meet at six.", mode: .natural, commands: false, tone: .formal, context: .none)
        let text = await inside.cleanLocally(dictionary: [], snippets: [], language: "en-IN")
        XCTAssertFalse(text.lowercased().contains("scratch"), text)
        XCTAssertTrue(text.contains("six"), text)
    }

    func testOnlyItsOwnTextIsRemoved() {
        let now = Date()
        let typed = ScratchThat.Typed(text: " Please call me tomorrow. OK.", at: now.addingTimeInterval(-20), app: "1 notes")
        func can(_ before: String, app: String? = "1 notes", at: Date = now) -> Bool { ScratchThat.canRemove(typed, app: app, before: before, now: at) }
        XCTAssertTrue(can("Hello. Please call me tomorrow. OK."))
        XCTAssertTrue(can("Hello. Please call me tomorrow. OK.", app: nil))
        XCTAssertTrue(can("Please call me tomorrow. OK."), "the app shows only the last part")
        XCTAssertFalse(can("OK."), "too little to tell it from typed text")
        XCTAssertFalse(can("Hello. Please call me tomorrow. OK. Thanks"))
        XCTAssertFalse(can(""))
        XCTAssertFalse(can("Hello. Please call me tomorrow. OK.", app: "2 mail"))
        XCTAssertFalse(can("Hello. Please call me tomorrow. OK.", at: now.addingTimeInterval(60)))
        XCTAssertFalse(can("Hello. Please call me tomorrow. OK.", at: now.addingTimeInterval(-60)))
        XCTAssertTrue(ScratchThat.canRemove(typed, app: nil, before: typed.text, within: 100, now: now.addingTimeInterval(60)))
        XCTAssertFalse(ScratchThat.canRemove(nil, app: nil, before: "Hello", now: now))
    }

    func testTheLastDictationIsRememberedAndForgotten() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "scratch-\(UUID().uuidString)"))
        let store = AppGroupStore(defaults: defaults)
        let typed = ScratchThat.Typed(text: "नमस्ते", replaced: "old", app: nil)
        store.saveTyped(typed)
        XCTAssertEqual(store.loadTyped()?.text, typed.text)
        XCTAssertEqual(store.loadTyped()?.replaced, "old")
        store.saveTyped(nil)
        XCTAssertNil(store.loadTyped())
    }
}
