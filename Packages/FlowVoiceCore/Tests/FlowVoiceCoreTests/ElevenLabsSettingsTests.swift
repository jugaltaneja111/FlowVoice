import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowVoiceCore

final class ElevenLabsSettingsTests: XCTestCase {
    func testSilentOrEmptyCapture() {
        XCTAssertTrue(KeyboardSpeechOutcome.nearSilent(Data()))
        XCTAssertTrue(KeyboardSpeechOutcome.nearSilent(Data(repeating: 0, count: 32000)))
        XCTAssertTrue(KeyboardSpeechOutcome.nearSilent(Data([255, 255, 0])))
        XCTAssertFalse(KeyboardSpeechOutcome.nearSilent(Data([0, 128])))
        XCTAssertFalse(KeyboardSpeechOutcome.nearSilent(Data([80, 0])))
    }

    func testNoSpeechIsNotAProviderFailure() {
        XCTAssertTrue(KeyboardSpeechOutcome.isEmpty(FlowVoiceAIError.emptyTranscript))
        XCTAssertTrue(KeyboardSpeechOutcome.isEmpty(NSError(domain: "kAFAssistantErrorDomain", code: 1110)))
        XCTAssertFalse(KeyboardSpeechOutcome.isEmpty(ScribeAccountError.rejected))
        XCTAssertFalse(KeyboardSpeechOutcome.isEmpty(URLError(.timedOut)))
    }

    func testInvalidKeyIsRedactedAndDistinctFromPermissions() throws {
        let url = URL(string: "https://example.com")!
        let response = HTTPURLResponse(url: url, statusCode: 400, httpVersion: nil, headerFields: nil)!
        let body = Data(#"{"detail":{"code":"invalid_api_key","request_id":"private-value"}}"#.utf8)
        XCTAssertThrowsError(try ElevenLabsClient.throwIfNeeded(data: body, response: response)) { error in
            guard case ScribeAccountError.rejected = error else { return XCTFail("Unexpected error") }
            XCTAssertFalse(error.localizedDescription.contains("private-value"))
        }
    }

    private struct Denied: SecretStore {
        let status: Int32
        func get(account: String) throws -> String? { throw SecretStoreError.unexpectedStatus(status) }
        func set(_ value: String, account: String) throws { throw SecretStoreError.unexpectedStatus(status) }
        func delete(account: String) throws { throw SecretStoreError.unexpectedStatus(status) }
    }

    func testResignedAppUsesAvailableKeychainAcrossLaunches() throws {
        let local = MemorySecretStore()
        let account = KeychainAccount.elevenLabsAPIKey
        let chain = VerifiedKeychains(stores: [Denied(status: -34018), local])
        try chain.set("first", account: account)
        try chain.set("second", account: account)
        let reopened = VerifiedKeychains(stores: [Denied(status: -34018), local])
        XCTAssertEqual(try reopened.get(account: account), "second")
        try reopened.delete(account: account)
        XCTAssertNil(try reopened.get(account: account))
    }

    func testLockedKeychainDoesNotSilentlyCreateAnotherKey() throws {
        let local = MemorySecretStore()
        let chain = VerifiedKeychains(stores: [Denied(status: -25308), local])
        XCTAssertThrowsError(try chain.set("sample", account: "a"))
        XCTAssertThrowsError(try chain.get(account: "a"))
        XCTAssertNil(try local.get(account: "a"))
    }

    func testUnusableKeychainReportsFailure() {
        let chain = VerifiedKeychains(stores: [Denied(status: -34018)])
        XCTAssertThrowsError(try chain.get(account: "a"))
        XCTAssertThrowsError(try chain.set("sample", account: "a"))
    }

    func testCustomRealtimeModelOverridesPreset() {
        var settings = ElevenLabsSettings(
            realtimeModelID: "scribe_v3_live",
            customRealtimeModelID: "scribe_v4_live"
        )
        XCTAssertEqual(settings.resolvedRealtimeModelID, "scribe_v4_live")
        settings.customRealtimeModelID = "  "
        XCTAssertEqual(settings.resolvedRealtimeModelID, "scribe_v3_live")
    }

    func testCustomBatchModelOverridesPreset() {
        let settings = ElevenLabsSettings(
            batchModelID: "scribe_v3",
            customBatchModelID: "scribe_v4"
        )
        XCTAssertEqual(settings.resolvedBatchModelID, "scribe_v4")
    }

    func testResolutionNeverHardcodesASingleModel() {
        let first = ElevenLabsModelCatalog.resolvedModelID(
            custom: "",
            selected: "scribe_v2_realtime",
            fallback: ElevenLabsModelCatalog.defaultRealtimeModel
        )
        let second = ElevenLabsModelCatalog.resolvedModelID(
            custom: "future_scribe_live",
            selected: "scribe_v3_live",
            fallback: ElevenLabsModelCatalog.defaultRealtimeModel
        )
        XCTAssertEqual(first, "scribe_v2_realtime")
        XCTAssertEqual(second, "future_scribe_live")
        XCTAssertNotEqual(first, second)
    }

    func testDiscoveredScribeModelsJoinPresets() {
        let discovered = ElevenLabsModelCatalog.discoveredSpeechToTextIDs(from: [
            ElevenLabsDiscoveredModel(modelID: "eleven_multilingual_v2", canDoTextToSpeech: true),
            ElevenLabsDiscoveredModel(modelID: "scribe_v4_live", canDoSpeechToText: true),
            ElevenLabsDiscoveredModel(modelID: "scribe_v4", canDoSpeechToText: true)
        ])
        XCTAssertEqual(discovered, ["scribe_v4_live", "scribe_v4"])
        XCTAssertTrue(ElevenLabsModelCatalog.realtimeChoices(discovered: discovered).contains("scribe_v4_live"))
        XCTAssertTrue(ElevenLabsModelCatalog.batchChoices(discovered: discovered).contains("scribe_v4"))
        XCTAssertFalse(ElevenLabsModelCatalog.batchChoices(discovered: discovered).contains("scribe_v4_live"))
    }

    func testSpeechEngineFallsBackWithoutKeyOrNetwork() {
        var settings = FlowVoiceSettings(speechEngine: .elevenLabs)
        let missingKey = SpeechEngineResolver.resolve(settings: settings, apiKey: "", isOnline: true, forKeyboard: true)
        XCTAssertFalse(missingKey.useElevenLabs)
        XCTAssertNotNil(missingKey.fallbackNote)

        let offline = SpeechEngineResolver.resolve(settings: settings, apiKey: "xi-test", isOnline: false, forKeyboard: true)
        XCTAssertFalse(offline.useElevenLabs)

        settings.privacyMode = true
        let privacy = SpeechEngineResolver.resolve(settings: settings, apiKey: "xi-test", isOnline: true, forKeyboard: false)
        XCTAssertFalse(privacy.useElevenLabs)
    }

    func testKeyboardRealtimeResolutionUsesRealtimeModel() {
        let settings = FlowVoiceSettings(
            speechEngine: .elevenLabs,
            elevenLabs: ElevenLabsSettings(
                keyboardMode: .realtime,
                realtimeModelID: "scribe_v2_realtime",
                batchModelID: "scribe_v2"
            )
        )
        let resolution = SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: "xi-test",
            isOnline: true,
            forKeyboard: true
        )
        XCTAssertTrue(resolution.useElevenLabs)
        XCTAssertEqual(resolution.modelID, "scribe_v2_realtime")
        XCTAssertEqual(resolution.summaryLabel, "ElevenLabs · scribe_v2_realtime")
    }

    func testLegacySettingsDecodeWithoutElevenLabsFields() throws {
        let json = """
        {"hybridMode":"auto","privacyMode":false,"cloudProvider":"openai","openAI":{"baseURL":"https://api.openai.com/v1","transcriptionModel":"gpt-4o-transcribe","chatModel":"gpt-4o-mini"},"groq":{"baseURL":"https://api.groq.com/openai/v1","transcriptionModel":"whisper-large-v3-turbo","chatModel":"llama-3.3-70b-versatile"},"languageCode":"en-US","defaultTone":"casual","defaultContext":"none","quietModeDefault":false,"holdToDictate":false}
        """.data(using: .utf8)!
        let settings = try JSONDecoder().decode(FlowVoiceSettings.self, from: json)
        XCTAssertEqual(settings.groq.chatModel, "openai/gpt-oss-120b")
        XCTAssertEqual(settings.openAI.chatModel, "gpt-6-luna")
        XCTAssertEqual(settings.speechEngine, .onDevice)
        XCTAssertEqual(settings.elevenLabs.resolvedRealtimeModelID, "scribe_v3_live")
    }

    func testSharedSecretStoreMigratesWithoutMirroring() throws {
        let defaults = UserDefaults(suiteName: "flowvoice.tests.secrets.\(UUID().uuidString)")!
        let store = SharedSecretStore(keychain: MemorySecretStore(), defaults: defaults)
        defaults.set("legacy", forKey: SharedSecretStore.elevenLabsAPIKeyDefaultsKey)
        XCTAssertEqual(try store.get(account: KeychainAccount.elevenLabsAPIKey), "legacy")
        XCTAssertNil(defaults.string(forKey: SharedSecretStore.elevenLabsAPIKeyDefaultsKey))
        try store.set("xi-keyboard", account: KeychainAccount.elevenLabsAPIKey)
        XCTAssertEqual(try store.get(account: KeychainAccount.elevenLabsAPIKey), "xi-keyboard")
        XCTAssertNil(defaults.string(forKey: SharedSecretStore.elevenLabsAPIKeyDefaultsKey))
        try store.delete(account: KeychainAccount.elevenLabsAPIKey)
        XCTAssertNil(try store.get(account: KeychainAccount.elevenLabsAPIKey))
    }
}
