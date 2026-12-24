import XCTest
@testable import FlowVoiceCore

final class KeyboardHandoffTests: XCTestCase {
    func testLaunchTimeoutUsesSnapshotUpdatedAtSoKeyboardReloadsStillFailLoudly() {
        var snapshot = DictationSessionSnapshot(phase: .launching, audioSessionActive: false)
        snapshot.updatedAt = Date().addingTimeInterval(-6)
        XCTAssertTrue(DictationFlow.shouldTimeoutLaunch(snapshot: snapshot, timeout: 5))

        snapshot.updatedAt = Date()
        XCTAssertFalse(DictationFlow.shouldTimeoutLaunch(snapshot: snapshot, timeout: 5))
    }

    func testLaunchDoesNotTimeoutWhenContainerIsReady() {
        var snapshot = DictationSessionSnapshot(
            phase: .launching,
            audioSessionActive: true,
            lastHeartbeat: Date()
        )
        snapshot.updatedAt = Date().addingTimeInterval(-30)
        XCTAssertFalse(DictationFlow.shouldTimeoutLaunch(snapshot: snapshot, timeout: 5))
    }

    func testTimeoutMessagesAreActionable() {
        let launching = DictationSessionSnapshot(phase: .launching)

        let noAccess = DictationFlow.launchTimedOut(
            snapshot: launching,
            diagnostics: KeyboardLaunchDiagnostics(hasFullAccess: false, appGroupAvailable: true)
        )
        XCTAssertEqual(noAccess.phase, .failed)
        XCTAssertTrue(noAccess.errorMessage?.contains("Full Access") == true)

        let noGroup = DictationFlow.launchTimedOut(
            snapshot: launching,
            diagnostics: KeyboardLaunchDiagnostics(hasFullAccess: true, appGroupAvailable: false)
        )
        XCTAssertTrue(noGroup.errorMessage?.contains("App Group") == true)

        let blocked = DictationFlow.launchTimedOut(
            snapshot: launching,
            diagnostics: KeyboardLaunchDiagnostics(
                hasFullAccess: true,
                appGroupAvailable: true,
                urlOpenAttempted: true,
                urlOpenSucceeded: false
            )
        )
        XCTAssertTrue(blocked.errorMessage?.contains("blocked opening FlowVoice") == true)
        XCTAssertTrue(blocked.errorMessage?.contains("Retry") == true)
    }

    func testCandidateSuiteNamesIncludeCanonicalFallback() {
        let names = AppGroupConstants.candidateSuiteNames()
        XCTAssertTrue(names.contains("group.com.jugaltaneja.flowvoice"))
    }

    func testWAVWriterProducesRIFFHeader() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flowvoice-test.wav")
        try WAVWriter.write(pcm16le: Data(count: 320), sampleRate: 16_000, to: url)
        let data = try Data(contentsOf: url)
        XCTAssertEqual(String(data: data.prefix(4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")
        try? FileManager.default.removeItem(at: url)
    }

    func testAppleFoundationCleanupFallsBackWhenUnavailable() async throws {
        let result = try await AppleFoundationCleanupProvider().cleanup(
            CleanupRequest(rawText: "um see you later", tone: .casual)
        )
        XCTAssertFalse(result.text.lowercased().hasPrefix("um"))
        XCTAssertEqual(result.engine, .onDevice)
    }

    func testKeyboardRecordsByItselfAfterOpeningTheAppEndedIt() throws {
        let name = "opening-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertFalse(AppOpening.endedKeyboard(defaults: defaults, build: "32"))
        AppOpening.begin(defaults: defaults, build: "32")
        XCTAssertTrue(AppOpening.endedKeyboard(defaults: defaults, build: "32"))
        XCTAssertFalse(AppOpening.endedKeyboard(defaults: defaults, build: "33"), "A new build tries again")
        AppOpening.end(defaults: defaults)
        XCTAssertFalse(AppOpening.endedKeyboard(defaults: defaults, build: "32"))
    }
}
