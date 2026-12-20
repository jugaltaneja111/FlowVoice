import XCTest
@testable import FlowVoiceCore

final class AppGroupIPCTests: XCTestCase {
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
