import XCTest
@testable import FlowVoiceCore

final class HybridRoutingTests: XCTestCase {
    func testAutoUsesCloudWhenOnlineAndKeyed() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .auto),
            online: true,
            apiKey: "sk-test"
        )
        let decision = router.routingDecision()
        XCTAssertTrue(decision.useCloud)
        XCTAssertEqual(decision.reason, "Cloud primary")
    }

    func testAutoFallsBackWhenOffline() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .auto),
            online: false,
            apiKey: "sk-test"
        )
        XCTAssertFalse(router.routingDecision().useCloud)
    }

    func testAutoFallsBackWhenAPIKeyMissing() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .auto),
            online: true,
            apiKey: nil
        )
        XCTAssertFalse(router.routingDecision().useCloud)
        XCTAssertEqual(router.routingDecision().reason, "No API key fallback")
    }

    func testPrivacyModeForcesOnDevice() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .auto, privacyMode: true),
            online: true,
            apiKey: "sk-test"
        )
        XCTAssertFalse(router.routingDecision().useCloud)
    }

    func testOnDeviceOnlyIgnoresCloud() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .onDeviceOnly),
            online: true,
            apiKey: "sk-test"
        )
        XCTAssertFalse(router.routingDecision().useCloud)
    }

    func testCloudOnlyReportsCloudEvenIfUnavailable() {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .cloudOnly),
            online: false,
            apiKey: nil
        )
        XCTAssertTrue(router.routingDecision().useCloud)
    }

    func testCleanupFallsBackToLocalWhenCloudUnavailable() async throws {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .auto),
            online: false,
            apiKey: "sk-test"
        )
        let result = try await router.cleanup(
            CleanupRequest(rawText: "um let's meet at 5 actually 6pm", tone: .casual)
        )
        XCTAssertEqual(result.engine, .onDevice)
        XCTAssertFalse(result.text.lowercased().contains("um"))
        XCTAssertTrue(result.text.contains("6"))
    }

    func testCloudOnlyThrowsWhenOffline() async {
        let router = makeRouter(
            settings: FlowVoiceSettings(hybridMode: .cloudOnly),
            online: false,
            apiKey: "sk-test"
        )
        do {
            _ = try await router.cleanup(CleanupRequest(rawText: "hello", tone: .casual))
            XCTFail("Expected cloud-only failure")
        } catch let error as FlowVoiceAIError {
            XCTAssertEqual(error, .cloudOnlyUnavailable("the device is offline"))
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testOnDeviceTranscriptionUsesInjectedEngine() async throws {
        let engine = MockSpeechEngine(text: "hello from device")
        let router = HybridAIRouter(
            settings: FlowVoiceSettings(hybridMode: .onDeviceOnly),
            secrets: MemorySecretStore(),
            network: StaticNetworkStatus(isOnline: true),
            onDeviceSpeech: engine
        )
        let audio = AudioPayload(fileURL: URL(fileURLWithPath: "/tmp/fake.wav"))
        let result = try await router.transcribe(TranscriptionRequest(audio: audio, languageCode: "en-US"))
        XCTAssertEqual(result.text, "hello from device")
        XCTAssertEqual(result.engine, .onDevice)
    }

    func testPrivacyOverridesCloudOnlyWithoutRequestingCredentials() async throws {
        let settings = FlowVoiceSettings(hybridMode: .cloudOnly, privacyMode: true)
        let router = makeRouter(settings: settings, online: true, apiKey: nil)
        let result = try await router.cleanup(CleanupRequest(rawText: "hello", tone: .casual))
        XCTAssertEqual(result.engine, .onDevice)
        for mode in [HybridMode.cloudOnly, .onDeviceOnly] {
            var config = FlowVoiceSettings(hybridMode: mode, privacyMode: mode == .cloudOnly)
            config.speechEngine = .elevenLabs
            XCTAssertFalse(SpeechEngineResolver.resolve(settings: config, apiKey: "test", isOnline: true, forKeyboard: true).useElevenLabs)
        }
    }

    func testLocalDictationNeedsNoProvider() async {
        let plan = WritingPlan("Flow new line", mode: .natural, commands: true, tone: .casual, context: .none)
        let result = await plan.cleanLocally(dictionary: [], snippets: [], language: "en")
        XCTAssertEqual(result, "\n")
        let literal = WritingPlan("Flow new line", mode: .verbatim, commands: true, tone: .casual, context: .none)
        let raw = await literal.cleanLocally(dictionary: [], snippets: [], language: "en")
        XCTAssertEqual(raw, "Flow new line")
    }

    func testActivityWindows() {
        let now = Date()
        func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: now)! }
        let report = DictationActivity(entries: [(now, 5), (day(-6), 2), (day(-7), 4), (day(-14), 10), (day(1), 8)], fortnight: false, now: now)
        XCTAssertEqual(report.daily, [2,0,0,0,0,0,5])
        XCTAssertEqual(report.previous, 4)
        XCTAssertEqual(report.activeDays, 2)
    }

    func testShortcutClipDuration() {
        for seconds in [0.0, -1, .nan, .infinity, 61] {
            XCTAssertFalse(FlowVoiceSettings.acceptsShortcutClip(seconds: seconds))
        }
        XCTAssertTrue(FlowVoiceSettings.acceptsShortcutClip(seconds: 60))
        XCTAssertTrue(FlowVoiceSettings.acceptsShortcutClip(seconds: 1))
    }

    func testShortcutPrivacyAndPreferences() throws {
        var settings = FlowVoiceSettings()
        XCTAssertFalse(settings.allowsShortcutSpeech)
        settings.speechEngine = .elevenLabs
        XCTAssertTrue(settings.allowsShortcutSpeech)
        settings.privacyMode = true
        XCTAssertFalse(settings.allowsShortcutSpeech)
        settings.privacyMode = false
        settings.hybridMode = .onDeviceOnly
        XCTAssertFalse(settings.allowsShortcutSpeech)
        settings.favourites = [.email]
        settings.writingInstructions = "Short sentences"
        let copy = try JSONDecoder().decode(FlowVoiceSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(copy.orderedModes.first, .email)
        XCTAssertEqual(copy.writingInstructions, settings.writingInstructions)
    }

    func testTemporaryStyleExpiry() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: UUID().uuidString))
        let now = Date()
        KeyboardAutomation.set(.chat, defaults: defaults, now: now)
        XCTAssertEqual(KeyboardAutomation.current(defaults: defaults, now: now), .chat)
        XCTAssertNil(KeyboardAutomation.current(defaults: defaults, now: now.addingTimeInterval(1800)))
        KeyboardAutomation.set(nil, defaults: defaults)
        XCTAssertNil(KeyboardAutomation.current(defaults: defaults, now: now))
    }

    func testMonthlyEstimate() {
        let now = Date()
        let earlier = Calendar.current.date(byAdding: .day, value: -30, to: now)!
        let report = DictationActivity(entries: [(now, 400), (earlier, 100)], fortnight: false, month: true, now: now)
        XCTAssertEqual(report.daily.count, 30)
        XCTAssertEqual(report.previous, 100)
        XCTAssertEqual(SpeakingPace([(400, 120)]).minutesSaved(typingSpeed: 40), 8)
        XCTAssertEqual(SpeakingPace([(400, 900)]).minutesSaved(typingSpeed: 40), 0)
    }

    func testPaceIgnoresDictationsWithoutALength() {
        // 90 words in 40 seconds, next to synced ones with no length.
        let pace = SpeakingPace([(90, 40), (500, 0), (36, .nan), (10, -1)])
        XCTAssertEqual(pace.wordsPerMinute, 135)
        XCTAssertEqual(pace.words, 90)
        XCTAssertEqual(pace.minutesSaved(typingSpeed: 40), 2)
        XCTAssertNil(SpeakingPace([(500, 0)]).wordsPerMinute)
        XCTAssertEqual(SpeakingPace([(500, 0)]).minutesSaved(typingSpeed: 40), 0)
    }

    private func makeRouter(settings: FlowVoiceSettings, online: Bool, apiKey: String?) -> HybridAIRouter {
        let secrets = MemorySecretStore()
        if let apiKey {
            try? secrets.set(apiKey, account: settings.apiKeyAccount)
        }
        return HybridAIRouter(
            settings: settings,
            secrets: secrets,
            network: StaticNetworkStatus(isOnline: online),
            onDeviceSpeech: MockSpeechEngine(text: "device")
        )
    }
}

/// Changes the settings while a request is starting, as another screen can.
private final class ChangingSecrets: SecretStore, @unchecked Sendable {
    var change: (() -> Void)?
    var asked: [String] = []
    func get(account: String) throws -> String? { asked.append(account); change?(); return "key" }
    func set(_ value: String, account: String) throws {}
    func delete(account: String) throws {}
}

extension HybridRoutingTests {
    func testSettingsChangedDuringARequestAreNotMixed() async {
        let secrets = ChangingSecrets()
        var before = FlowVoiceSettings(hybridMode: .cloudOnly), after = FlowVoiceSettings(hybridMode: .onDeviceOnly)
        before.cloudProvider = .openai
        after.cloudProvider = .groq
        before.openAI.baseURL = "http://127.0.0.1:9"
        let router = HybridAIRouter(settings: before, secrets: secrets, network: StaticNetworkStatus(isOnline: true), onDeviceSpeech: MockSpeechEngine(text: ""))
        secrets.change = { router.updateSettings(after) }
        _ = try? await router.cleanup(CleanupRequest(rawText: "hello", tone: .casual))
        XCTAssertGreaterThan(secrets.asked.count, 1)
        XCTAssertEqual(Set(secrets.asked), [KeychainAccount.openAIAPIKey])
    }

    func testCancelledRequestDoesNotFallBack() async {
        var settings = FlowVoiceSettings(hybridMode: .auto)
        settings.openAI.baseURL = "http://127.0.0.1:9"
        let router = HybridAIRouter(settings: settings, secrets: ChangingSecrets(), network: StaticNetworkStatus(isOnline: true), onDeviceSpeech: MockSpeechEngine(text: ""))
        let task = Task { () -> Bool in
            withUnsafeCurrentTask { $0?.cancel() }
            do { _ = try await router.cleanup(CleanupRequest(rawText: "hello", tone: .casual)); return false }
            catch { return error is CancellationError }
        }
        let stopped = await task.value
        XCTAssertTrue(stopped)
        let result = try? await router.cleanup(CleanupRequest(rawText: "hello", tone: .casual))
        XCTAssertEqual(result?.engine, .onDevice)
    }
}

private struct MockSpeechEngine: OnDeviceSpeechEngine {
    var text: String

    func transcribe(
        audioFileURL: URL,
        languageCode: String,
        hints: [String],
        requiresOnDevice: Bool
    ) async throws -> TranscriptionResult {
        TranscriptionResult(text: text, languageCode: languageCode, engine: .onDevice, providerName: "mock")
    }
}
