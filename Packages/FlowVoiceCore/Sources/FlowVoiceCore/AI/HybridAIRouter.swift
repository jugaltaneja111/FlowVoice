import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct HybridRoutingDecision: Equatable, Sendable {
    public var useCloud: Bool
    public var reason: String

    public init(useCloud: Bool, reason: String) {
        self.useCloud = useCloud
        self.reason = reason
    }
}

public final class HybridAIRouter: @unchecked Sendable {
    private let lock = NSLock()
    private var settings: FlowVoiceSettings
    private let secrets: SecretStore
    private let network: NetworkStatusProviding
    private let onDeviceSpeech: OnDeviceSpeechEngine
    private let session: URLSession
    private let localCleanup = LocalCleanupProvider()
    private let appleCleanup = AppleFoundationCleanupProvider()
    private let localMeetings = LocalMeetingAnalysisProvider()

    public init(
        settings: FlowVoiceSettings,
        secrets: SecretStore,
        network: NetworkStatusProviding,
        onDeviceSpeech: OnDeviceSpeechEngine,
        session: URLSession = .shared
    ) {
        self.settings = settings
        self.secrets = secrets
        self.network = network
        self.onDeviceSpeech = onDeviceSpeech
        self.session = session
    }

    public func updateSettings(_ settings: FlowVoiceSettings) {
        lock.lock()
        self.settings = settings
        lock.unlock()
    }

    public func currentSettings() -> FlowVoiceSettings {
        lock.lock()
        defer { lock.unlock() }
        return settings
    }

    public func routingDecision() -> HybridRoutingDecision {
        let settings = currentSettings()
        if settings.privacyMode || settings.hybridMode == .onDeviceOnly {
            return HybridRoutingDecision(useCloud: false, reason: "On-device / privacy mode")
        }
        let key = (try? secrets.get(account: settings.apiKeyAccount)) ?? ""
        let hasKey = !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if settings.hybridMode == .cloudOnly {
            if !network.isOnline {
                return HybridRoutingDecision(useCloud: true, reason: "Cloud only, but offline")
            }
            if !hasKey {
                return HybridRoutingDecision(useCloud: true, reason: "Cloud only, missing API key")
            }
            return HybridRoutingDecision(useCloud: true, reason: "Cloud only")
        }
        if !network.isOnline {
            return HybridRoutingDecision(useCloud: false, reason: "Offline fallback")
        }
        if !hasKey {
            return HybridRoutingDecision(useCloud: false, reason: "No API key fallback")
        }
        return HybridRoutingDecision(useCloud: true, reason: "Cloud primary")
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        let settings = currentSettings()
        let apiKey = (try? secrets.get(account: KeychainAccount.elevenLabsAPIKey)) ?? ""
        let speech = SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: apiKey,
            isOnline: network.isOnline,
            forKeyboard: false
        )
        if speech.useElevenLabs {
            do {
                return try await ElevenLabsTranscriptionProvider(
                    client: ElevenLabsClient(session: session),
                    settings: settings.elevenLabs,
                    apiKey: apiKey,
                    diarize: request.diarize && settings.elevenLabs.speakerDiarizationInNotetaker
                ).transcribe(request)
            } catch {
                var fallback = try await OnDeviceTranscriptionProvider(speechEngine: onDeviceSpeech).transcribe(request)
                fallback.providerName = "On-device Apple Speech"
                return fallback
            }
        }

        return try await OnDeviceTranscriptionProvider(speechEngine: onDeviceSpeech).transcribe(request)
    }

    public func speechEngineResolution(forKeyboard: Bool = false) -> SpeechEngineResolution {
        let settings = currentSettings()
        let apiKey = (try? secrets.get(account: KeychainAccount.elevenLabsAPIKey)) ?? ""
        return SpeechEngineResolver.resolve(
            settings: settings,
            apiKey: apiKey,
            isOnline: network.isOnline,
            forKeyboard: forKeyboard
        )
    }

    public func activeSpeechEngineLabel() -> String {
        speechEngineResolution().summaryLabel
    }

    public func cleanup(_ request: CleanupRequest) async throws -> CleanupResult {
        let decision = routingDecision()
        if decision.useCloud && currentSettings().hybridMode == .cloudOnly {
            try ensureCloudReady(decision)
            return try await cloudCleanupProvider().cleanup(request)
        }
        if decision.useCloud {
            do {
                return try await cloudCleanupProvider().cleanup(request)
            } catch {
                if AppleFoundationCleanup.isAvailable, let result = try? await appleCleanup.cleanup(request) {
                    return result
                }
                return try await localCleanup.cleanup(request)
            }
        }
        if AppleFoundationCleanup.isAvailable, let result = try? await appleCleanup.cleanup(request) {
            return result
        }
        return try await localCleanup.cleanup(request)
    }

    /// A missing text credential must not discard successful speech recognition.
    /// Keep Cloud Only strict by skipping cleanup instead of switching providers.
    public func cleanupDictation(_ request: CleanupRequest) async throws -> CleanupResult? {
        do {
            return try await cleanup(request)
        } catch FlowVoiceAIError.missingAPIKey {
            return nil
        }
    }

    public func activeCleanupEngineLabel() -> String {
        let decision = routingDecision()
        if decision.useCloud {
            return "Cloud · \(currentSettings().cloudProvider.displayName)"
        }
        if AppleFoundationCleanup.isAvailable {
            return "On-device · Apple AI"
        }
        return "On-device · Local cleanup"
    }

    public func lastSpeechFallbackNote() -> String? {
        speechEngineResolution().fallbackNote
    }

    public func analyzeMeeting(_ request: MeetingAnalysisRequest) async throws -> MeetingAnalysisResult {
        let decision = routingDecision()
        if decision.useCloud && currentSettings().hybridMode == .cloudOnly {
            try ensureCloudReady(decision)
            return try await cloudMeetingProvider().analyze(request)
        }
        if decision.useCloud {
            do {
                return try await cloudMeetingProvider().analyze(request)
            } catch {
                return try await localMeetings.analyze(request)
            }
        }
        return try await localMeetings.analyze(request)
    }

    public func ask(_ request: AskAIRequest) async throws -> AskAIResult {
        let decision = routingDecision()
        if decision.useCloud && currentSettings().hybridMode == .cloudOnly {
            try ensureCloudReady(decision)
            return try await cloudMeetingProvider().ask(request)
        }
        if decision.useCloud {
            do {
                return try await cloudMeetingProvider().ask(request)
            } catch {
                return try await localMeetings.ask(request)
            }
        }
        return try await localMeetings.ask(request)
    }

    public func dictionaryHints(from entries: [DictionaryEntryDTO]) -> [String] {
        DictionaryCorrector().hints(from: entries)
    }

    private func ensureCloudReady(_ decision: HybridRoutingDecision) throws {
        if !network.isOnline {
            throw FlowVoiceAIError.cloudOnlyUnavailable("the device is offline")
        }
        let settings = currentSettings()
        let key = (try? secrets.get(account: settings.apiKeyAccount)) ?? ""
        if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw FlowVoiceAIError.missingAPIKey
        }
        guard decision.useCloud, !settings.privacyMode else { throw FlowVoiceAIError.cloudOnlyUnavailable("Privacy Mode is enabled") }
    }

    private func cloudClient() throws -> OpenAICompatibleClient {
        let settings = currentSettings()
        guard let key = try secrets.get(account: settings.apiKeyAccount),
              !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FlowVoiceAIError.missingAPIKey
        }
        return CloudProviderFactory.makeClient(settings: settings, apiKey: key, session: session)
    }

    private func cloudTranscriptionProvider() throws -> CloudTranscriptionProvider {
        CloudTranscriptionProvider(client: try cloudClient())
    }

    private func cloudCleanupProvider() throws -> CloudCleanupProvider {
        CloudCleanupProvider(client: try cloudClient())
    }

    private func cloudMeetingProvider() throws -> CloudMeetingAnalysisProvider {
        CloudMeetingAnalysisProvider(client: try cloudClient())
    }
}
