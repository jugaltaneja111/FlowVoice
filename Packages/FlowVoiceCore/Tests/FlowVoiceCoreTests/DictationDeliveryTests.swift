import XCTest
@testable import FlowVoiceCore

final class DictationDeliveryTests: XCTestCase {
    private func done(_ text: String = "See you tomorrow.", ago: TimeInterval = 0, id: UUID = UUID()) -> DictationSessionSnapshot {
        DictationSessionSnapshot(sessionID: id, phase: .completed, finalText: text, updatedAt: Date().addingTimeInterval(-ago))
    }
    private func look(_ before: String?, _ after: String? = nil, selected: String? = nil, hasText: Bool? = nil) -> DictationDelivery.Look {
        .init(before: before, after: after, selected: selected, hasText: hasText ?? !((before ?? "") + (after ?? "")).isEmpty)
    }

    func testOnlyTheKeyboardOnTheScreenTypes() {
        let text = done()
        XCTAssertEqual(DictationDelivery.next(text, typed: nil, onScreen: false, connected: true, waited: 60), .wait)
        XCTAssertEqual(DictationDelivery.next(text, typed: nil, onScreen: true, connected: true, waited: 0), .type)
    }

    func testWaitsForATextBoxButNotForever() {
        let text = done()
        XCTAssertEqual(DictationDelivery.next(text, typed: nil, onScreen: true, connected: false, waited: 0.3), .wait)
        XCTAssertEqual(DictationDelivery.next(text, typed: nil, onScreen: true, connected: false, waited: 2), .type)
    }

    func testAnOldDictationIsOffered() {
        XCTAssertEqual(DictationDelivery.next(done(ago: 90), typed: nil, onScreen: true, connected: true, waited: 0), .type)
        XCTAssertEqual(DictationDelivery.next(done(ago: 600), typed: nil, onScreen: true, connected: true, waited: 0), .offer)
        XCTAssertEqual(DictationDelivery.next(done(ago: 600), typed: nil, onScreen: false, connected: true, waited: 0), .wait)
    }

    func testNothingIsTypedTwiceOrBeforeItIsFinished() {
        let id = UUID()
        XCTAssertEqual(DictationDelivery.next(done(id: id), typed: id, onScreen: true, connected: true, waited: 9), .nothing)
        XCTAssertEqual(DictationDelivery.next(done("  "), typed: nil, onScreen: true, connected: true, waited: 9), .nothing)
        for phase in DictationPhase.allCases where phase != .completed {
            XCTAssertEqual(DictationDelivery.next(.init(phase: phase, finalText: "Hello"), typed: nil, onScreen: true, connected: true, waited: 9), .nothing)
        }
        // "New line" is a dictation too.
        XCTAssertEqual(DictationDelivery.next(done("\n"), typed: nil, onScreen: true, connected: true, waited: 0), .type)
    }

    func testArrival() {
        func check(_ text: String, _ old: DictationDelivery.Look, _ new: DictationDelivery.Look) -> DictationDelivery.Arrival { DictationDelivery.arrival(of: text, from: old, to: new) }
        XCTAssertEqual(check("See you.", look(nil), look("See you.")), .arrived)
        XCTAssertEqual(check(" See you.", look("Hi,"), look("Hi, See you.")), .arrived)
        XCTAssertEqual(check("कल मिलते हैं।", look(""), look("कल मिलते हैं।")), .arrived)
        // Only the end of a long text is shown, and line breaks differ.
        XCTAssertEqual(check("- first\n- second", look("x"), look("- second")), .arrived)
        // Apps that only say that there is some text.
        XCTAssertEqual(check("See you.", look(nil, hasText: false), look(nil, hasText: true)), .arrived)
        // Selected text was replaced.
        XCTAssertEqual(check("team", look("Dear ", selected: "all"), look("Dear team")), .arrived)
        XCTAssertEqual(check("\n", look("Hi"), look("Hi\n")), .arrived)
        // Nothing came.
        XCTAssertEqual(check("See you.", look(nil, hasText: false), look(nil, hasText: false)), .missing)
        XCTAssertEqual(check("See you.", look("Hi,"), look("Hi,")), .missing)
        XCTAssertEqual(check("See you.", look("Hi,", " all"), look("Hi,", " all")), .missing)
        // No way to tell.
        XCTAssertEqual(check("See you.", look(nil, hasText: true), look(nil, hasText: true)), .unknown)
        XCTAssertEqual(check("See you.", look("See you."), look("See you.")), .unknown)
    }

    func testReportHoldsNoWords() {
        let line = DeliveryReport(arrival: .missing, waited: 3.4, connected: false, keyboards: 2).line(at: Date(timeIntervalSince1970: 0), in: TimeZone(identifier: "UTC")!)
        XCTAssertEqual(line, "Did not arrive · 1 Jan 00:00 · after 3 s · not connected · keyboards 2")
    }

    func testAppThatOpensLateStillRecords() {
        let command = DictationCommand(kind: .start)
        // The keyboard waited, gave up and began by itself.
        let own = DictationSessionSnapshot(phase: .recording)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: own, command: command, done: nil, routeName: "Mic").phase, .ready)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: .init(phase: .launching), command: command, done: nil, routeName: "Mic").phase, .ready)
        // Not for a request that was dealt with, is old, or is no request to record.
        XCTAssertEqual(DictationFlow.appOpened(snapshot: own, command: command, done: command.id, routeName: "Mic").phase, .recording)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: own, command: .init(kind: .start, issuedAt: Date().addingTimeInterval(-90)), done: nil, routeName: "Mic").phase, .recording)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: own, command: .init(kind: .stop), done: nil, routeName: "Mic").phase, .recording)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: own, command: nil, done: nil, routeName: "Mic").phase, .recording)
        XCTAssertEqual(DictationFlow.appOpened(snapshot: .init(phase: .processing), command: command, done: nil, routeName: "Mic").phase, .processing)
    }

    func testWordsSaidBeforeTheAppOpenedAreKept() throws {
        let folder = FileManager.default.temporaryDirectory
        let first = try RecordingFile(url: folder.appendingPathComponent(RecordingFile.newName()))
        let second = try RecordingFile(url: folder.appendingPathComponent(RecordingFile.newName()))
        defer { [first, second].forEach { try? FileManager.default.removeItem(at: $0.url) } }
        first.append(Data(count: 32_000))
        XCTAssertNil(RecordingFile.spoken(in: first.url), "Only silence")
        var loud = Data()
        for i in 0..<16_000 { withUnsafeBytes(of: Int16(sin(Double(i) / 8) * 9_000).littleEndian) { loud.append(contentsOf: $0) } }
        first.append(loud)
        // The keyboard has not closed its file yet.
        let spoken = try XCTUnwrap(RecordingFile.spoken(in: first.url))
        XCTAssertEqual(spoken.count, 64_000)
        second.append(spoken)
        second.append(loud)
        XCTAssertEqual(second.seconds, 3, accuracy: 0.001)
        XCTAssertNil(RecordingFile.spoken(in: folder.appendingPathComponent("none.wav")))
    }

    func testListeningWithNobodyRecordingIsNoticed() throws {
        let name = "capture-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = AppGroupStore(defaults: defaults)
        func state(capturing: Bool, began: TimeInterval) -> DictationSessionSnapshot {
            var snapshot = DictationSessionSnapshot(phase: .recording)
            snapshot.updatedAt = Date().addingTimeInterval(-began)
            store.saveSnapshot(snapshot)
            store.saveHeartbeat(active: true, capturing: capturing)
            return store.loadSnapshot()
        }
        XCTAssertFalse(DictationFlow.isAbandoned(state(capturing: true, began: 600)))
        XCTAssertFalse(DictationFlow.isAbandoned(state(capturing: false, began: 1)), "The app may be about to begin")
        XCTAssertTrue(DictationFlow.isAbandoned(state(capturing: false, began: 10)))
        // Saving the state never stores the app's report with it.
        XCTAssertNil(try DictationIPCCodec.decode(DictationSessionSnapshot.self, from: DictationIPCCodec.encode(state(capturing: true, began: 1))).isContainerCapturing)
    }

    func testStartingAgainOnlyWhenTheAppDidNot() {
        var ready = DictationSessionSnapshot(phase: .ready, audioSessionActive: true, lastHeartbeat: Date())
        ready.updatedAt = Date()
        XCTAssertFalse(DictationFlow.shouldStartAgain(ready), "The app is about to start the recording that was asked for")
        ready.updatedAt = Date().addingTimeInterval(-4)
        XCTAssertTrue(DictationFlow.shouldStartAgain(ready))
        ready.phase = .recording
        XCTAssertFalse(DictationFlow.shouldStartAgain(ready))
    }
}
