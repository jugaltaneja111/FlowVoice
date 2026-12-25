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

    func testKeyboardAppIsRememberedByItsProcess() throws {
        let name = "host-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        HostProcess.set(500, defaults: defaults)
        XCTAssertNil(HostProcess.app(defaults: defaults, start: 1000))
        HostProcess.remember("chat", process: 500, defaults: defaults, start: 1000)
        HostProcess.remember("mail", process: 600, defaults: defaults, start: 1000)
        XCTAssertEqual(HostProcess.app(defaults: defaults, start: 1001), "chat")
        XCTAssertNil(HostProcess.app(defaults: defaults, start: 1000, now: Date().addingTimeInterval(90_000)), "Too long ago")
        XCTAssertNil(HostProcess.app(defaults: defaults, start: 9000), "Numbers are given out again after a restart")
        HostProcess.remember("chat", process: 700, defaults: defaults, start: 1000)
        XCTAssertNil(HostProcess.app(defaults: defaults, start: 1000), "The app started again")
        HostProcess.remember("notes", process: 700, defaults: defaults, start: 1000)
        HostProcess.set(700, defaults: defaults)
        XCTAssertEqual(HostProcess.app(defaults: defaults, start: 1000), "notes", "The number belongs to the newer app")
        HostProcess.set(nil, defaults: defaults)
        XCTAssertNil(HostProcess.app(defaults: defaults, start: 1000), "An old number is not used")
    }
}
