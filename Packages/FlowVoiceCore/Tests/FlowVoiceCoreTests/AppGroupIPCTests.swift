import XCTest
@testable import FlowVoiceCore

final class AppGroupIPCTests: XCTestCase {
    func testKeyboardHistoryReopensAndAcknowledgesOnce() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = KeyboardHistoryInbox(root: root)
        var row = DictationRecordDTO(rawText: "um hello world", cleanedText: "Hello world",
            languageCode: "en-IN", tone: .casual, engine: .cloud, durationSeconds: 2, wordCount: 2)
        try inbox.enqueue(row)
        try inbox.enqueue(row)
        let reopened = KeyboardHistoryInbox(root: root)
        XCTAssertEqual(try reopened.pendingIDs(), [row.id])
        let saved = try reopened.read(row.id)
        XCTAssertEqual(saved.rawText, row.rawText)
        XCTAssertEqual(saved.cleanedText, row.cleanedText)
        XCTAssertEqual(saved.wordsPerMinute, 60)
        try reopened.acknowledge(saved.id)
        row.cleanedText = "   "
        try inbox.enqueue(row)
        XCTAssertTrue(try reopened.pendingIDs().isEmpty)
    }

    func testCommandRoundTrip() throws {
        let command = DictationCommand(
            kind: .start,
            languageCode: "fr-FR",
            tone: .formal,
            context: .email,
            quietMode: true
        )
        let data = try DictationIPCCodec.encode(command)
        let decoded = try DictationIPCCodec.decode(DictationCommand.self, from: data)
        XCTAssertEqual(decoded.kind, .start)
        XCTAssertEqual(decoded.languageCode, "fr-FR")
        XCTAssertEqual(decoded.tone, .formal)
        XCTAssertEqual(decoded.context, .email)
        XCTAssertTrue(decoded.quietMode)
        XCTAssertEqual(decoded.id, command.id)
    }

    func testSnapshotRoundTripAndStringCodec() throws {
        var snapshot = DictationSessionSnapshot(
            phase: .processing,
            partialText: "hello",
            finalText: "",
            audioSessionActive: true,
            lastHeartbeat: Date(timeIntervalSince1970: 1_700_000_000),
            languageCode: "en-US",
            tone: .casual,
            quietMode: false,
            engine: .cloud
        )
        snapshot.errorMessage = nil
        let string = try DictationIPCCodec.encodeToString(snapshot)
        let decoded = try DictationIPCCodec.decodeFromString(DictationSessionSnapshot.self, from: string)
        XCTAssertEqual(decoded.phase, .processing)
        XCTAssertEqual(decoded.partialText, "hello")
        XCTAssertEqual(decoded.engine, .cloud)
        XCTAssertTrue(decoded.audioSessionActive)
        XCTAssertEqual(decoded.inputRouteName, "iPhone Microphone")
    }

    func testLegacySnapshotDecodesWithoutMeterFields() throws {
        let json = """
        {"audioSessionActive":true,"finalText":"","languageCode":"en-US","partialText":"Listening","phase":"recording","quietMode":false,"sessionID":"00000000-0000-0000-0000-000000000001","tone":"casual","updatedAt":"2026-01-01T00:00:00Z"}
        """
        let decoded = try DictationIPCCodec.decodeFromString(DictationSessionSnapshot.self, from: json)
        XCTAssertEqual(decoded.phase, .recording)
        XCTAssertEqual(decoded.audioLevel, 0)
        XCTAssertEqual(decoded.inputRouteName, "iPhone Microphone")
    }

    func testIPCStateTransitionsForKeyboardHandoff() {
        var idle = DictationSessionSnapshot(phase: .idle, audioSessionActive: false)
        let coldStart = DictationFlow.keyboardMicTapped(
            snapshot: idle,
            languageCode: "en-US",
            tone: .casual,
            context: .none,
            quietMode: false
        )
        XCTAssertTrue(coldStart.shouldOpenContainerApp)
        XCTAssertEqual(coldStart.snapshot.phase, .launching)
        XCTAssertEqual(coldStart.command?.kind, .start)

        idle.audioSessionActive = true
        idle.lastHeartbeat = Date()
        let warmStart = DictationFlow.keyboardMicTapped(
            snapshot: idle,
            languageCode: "en-US",
            tone: .formal,
            context: .email,
            quietMode: true
        )
        XCTAssertFalse(warmStart.shouldOpenContainerApp)
        XCTAssertEqual(warmStart.snapshot.phase, .recording)
        XCTAssertEqual(warmStart.command?.kind, .start)

        let recording = DictationFlow.recording(snapshot: warmStart.snapshot, routeName: "iPhone Microphone", level: 0.6)
        XCTAssertEqual(recording.phase, .recording)
        XCTAssertEqual(recording.inputRouteName, "iPhone Microphone")
        XCTAssertEqual(recording.audioLevel, 0.6)

        let finished = DictationFlow.finish(snapshot: recording)
        XCTAssertEqual(finished.0.phase, .processing)
        XCTAssertEqual(finished.0.partialText, "Cleaning up...")
        XCTAssertEqual(finished.1.kind, .stop)

        let cancelled = DictationFlow.cancel(snapshot: recording)
        XCTAssertEqual(cancelled.0.phase, .cancelled)
        XCTAssertEqual(cancelled.1.kind, .cancel)

        let timedOut = DictationFlow.launchTimedOut(snapshot: coldStart.snapshot)
        XCTAssertEqual(timedOut.phase, .failed)
        XCTAssertNotNil(timedOut.errorMessage)
        XCTAssertTrue(DictationFlow.shouldTimeoutLaunch(
            snapshot: {
                var stale = coldStart.snapshot
                stale.updatedAt = Date().addingTimeInterval(-9)
                return stale
            }()
        ))
    }

    func testMeterRoundTripInMemoryDefaults() {
        let suite = "flowvoice.meter.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppGroupStore(defaults: defaults)
        store.publishMeter(level: 0.42, routeName: "iPhone Microphone")
        let meter = store.loadMeter()
        XCTAssertEqual(meter.level, 0.42, accuracy: 0.001)
        XCTAssertEqual(meter.routeName, "iPhone Microphone")
        defaults.removePersistentDomain(forName: suite)
    }

    func testAppGroupStorePersistsSnapshotAndCommandInMemoryDefaults() {
        let suite = "flowvoice.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = AppGroupStore(defaults: defaults)

        var snapshot = DictationSessionSnapshot(phase: .recording, partialText: "live text")
        snapshot.finalText = ""
        store.saveSnapshot(snapshot)
        XCTAssertEqual(store.loadSnapshot().phase, .recording)
        XCTAssertEqual(store.loadSnapshot().partialText, "live text")

        let command = DictationCommand(kind: .stop, languageCode: "de-DE", tone: .veryCasual)
        store.saveCommand(command)
        XCTAssertEqual(store.loadCommand()?.kind, .stop)
        XCTAssertEqual(store.loadCommand()?.languageCode, "de-DE")

        store.saveLastInsertedText("inserted")
        XCTAssertEqual(store.loadLastInsertedText(), "inserted")
        defaults.removePersistentDomain(forName: suite)
    }

    func testHeartbeatReadinessWindow() {
        var snapshot = DictationSessionSnapshot(
            audioSessionActive: true,
            lastHeartbeat: Date()
        )
        XCTAssertTrue(snapshot.isContainerReady)

        snapshot.lastHeartbeat = Date().addingTimeInterval(-30)
        XCTAssertFalse(snapshot.isContainerReady)

        snapshot.audioSessionActive = false
        snapshot.lastHeartbeat = Date()
        XCTAssertFalse(snapshot.isContainerReady)
    }

    func testSettingsStoreRoundTrip() {
        let suite = "flowvoice.settings.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let store = SettingsStore(defaults: defaults)
        var settings = FlowVoiceSettings.default
        settings.hybridMode = .onDeviceOnly
        settings.quietModeDefault = true
        settings.languageCode = "ja-JP"
        settings.cloudProvider = .groq
        store.save(settings)
        let loaded = store.load()
        XCTAssertEqual(loaded.hybridMode, .onDeviceOnly)
        XCTAssertTrue(loaded.quietModeDefault)
        XCTAssertEqual(loaded.languageCode, "ja-JP")
        XCTAssertEqual(loaded.cloudProvider, .groq)
        defaults.removePersistentDomain(forName: suite)
    }
}
