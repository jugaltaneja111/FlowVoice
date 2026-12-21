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

    func testSpeechKeyAlonePreservesDictationWithoutCloudOnlyCleanup() async throws {
        let secrets = MemorySecretStore()
        try secrets.set("speech-only", account: KeychainAccount.elevenLabsAPIKey)
        let router = HybridAIRouter(settings: FlowVoiceSettings(hybridMode: .cloudOnly),
                                    secrets: secrets, network: StaticNetworkStatus(isOnline: true),
                                    onDeviceSpeech: MockSpeechEngine(text: "device"))
        let request = CleanupRequest(rawText: "Keep my words", tone: .casual)
        let result = try await router.cleanupDictation(request)
        XCTAssertNil(result)
        do {
            _ = try await router.cleanup(request)
            XCTFail("Explicit cloud rewrite should still require a text key")
        } catch FlowVoiceAIError.missingAPIKey {}
    }

    func testAutoDictationStillCleansWithoutTextKey() async throws {
        let router = makeRouter(settings: FlowVoiceSettings(hybridMode: .auto), online: true, apiKey: nil)
        let result = try await router.cleanupDictation(CleanupRequest(rawText: "Hello world", tone: .casual))
        XCTAssertNotNil(result)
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
