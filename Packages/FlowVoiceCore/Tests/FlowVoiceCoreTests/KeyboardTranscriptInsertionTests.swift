import XCTest
@testable import FlowVoiceCore

final class KeyboardTranscriptInsertionTests: XCTestCase {
    func testDoesNotInsertWhileStillListeningEvenIfPartialLooksLikeSpeech() {
        let session = UUID()
        let snapshot = DictationSessionSnapshot(
            sessionID: session,
            phase: .recording,
            partialText: "Hello",
            finalText: "Hello how are you"
        )
        let decision = KeyboardTranscriptInsertion.decide(
            snapshot: snapshot,
            lastInsertedSession: nil,
            documentContextBeforeInput: nil
        )
        XCTAssertFalse(decision.shouldInsert)
        XCTAssertEqual(KeyboardTranscriptInsertion.livePreview(from: snapshot), "Hello")
    }

    func testInsertsFullCleanedSentenceOnceOnCompletion() {
        let session = UUID()
        var snapshot = DictationSessionSnapshot(
            sessionID: session,
            phase: .completed,
            partialText: "Hello how are you",
            finalText: "Hello how are you"
        )
        let first = KeyboardTranscriptInsertion.decide(
            snapshot: snapshot,
            lastInsertedSession: nil,
            documentContextBeforeInput: nil
        )
        XCTAssertTrue(first.shouldInsert)
        XCTAssertEqual(first.text, "Hello how are you")

        let duplicate = KeyboardTranscriptInsertion.decide(
            snapshot: snapshot,
            lastInsertedSession: session,
            documentContextBeforeInput: "Hello how are you"
        )
        XCTAssertFalse(duplicate.shouldInsert)

        snapshot.sessionID = UUID()
        let nextSession = KeyboardTranscriptInsertion.decide(
            snapshot: snapshot,
            lastInsertedSession: session,
            documentContextBeforeInput: "Hello how are you"
        )
        XCTAssertTrue(nextSession.shouldInsert)
        XCTAssertEqual(nextSession.text, " Hello how are you")
    }

    func testDoesNotInsertEmptyOrPlaceholderFinalText() {
        let empty = DictationSessionSnapshot(phase: .completed, finalText: "   ")
        XCTAssertFalse(
            KeyboardTranscriptInsertion.decide(
                snapshot: empty,
                lastInsertedSession: nil,
                documentContextBeforeInput: nil
            ).shouldInsert
        )

        let listening = DictationSessionSnapshot(phase: .recording, partialText: "Listening")
        XCTAssertNil(KeyboardTranscriptInsertion.livePreview(from: listening))
    }

    func testFinalizedTranscriptPrefersFinalThenLatestPartial() {
        XCTAssertEqual(
            KeyboardTranscriptInsertion.finalizedTranscript(
                finalText: "Hello how are you",
                latestPartial: "Hello"
            ),
            "Hello how are you"
        )
        XCTAssertEqual(
            KeyboardTranscriptInsertion.finalizedTranscript(
                finalText: "  ",
                latestPartial: "Hello how are you"
            ),
            "Hello how are you"
        )
        XCTAssertEqual(
            KeyboardTranscriptInsertion.finalizedTranscript(finalText: nil, latestPartial: nil),
            ""
        )
    }

    func testPersistedLastInsertedSessionSurvivesKeyboardReload() {
        let suite = "flowvoice.insert.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppGroupStore(defaults: defaults)
        let session = UUID()
        store.saveLastInsertedSession(session)
        XCTAssertEqual(store.loadLastInsertedSession(), session)
        defaults.removePersistentDomain(forName: suite)
    }
}
