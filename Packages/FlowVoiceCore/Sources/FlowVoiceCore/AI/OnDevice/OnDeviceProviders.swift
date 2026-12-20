import Foundation

public struct OnDeviceTranscriptionProvider: TranscriptionProvider {
    public var name: String { speechEngine is UnavailableOnDeviceSpeechEngine ? "On-Device Speech" : "On-Device Speech" }
    public var engine: AIEngineKind { .onDevice }
    private let speechEngine: OnDeviceSpeechEngine

    public init(speechEngine: OnDeviceSpeechEngine) {
        self.speechEngine = speechEngine
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        var result = try await speechEngine.transcribe(
            audioFileURL: request.audio.fileURL,
            languageCode: request.languageCode ?? LanguageCatalog.defaultLanguageCode,
            hints: request.dictionaryHints,
            requiresOnDevice: true
        )
        result.engine = .onDevice
        if result.providerName.isEmpty {
            result.providerName = name
        }
        return result
    }
}

public struct LocalCleanupProvider: TextCleanupProvider {
    public var name: String { "Local Cleanup" }
    public var engine: AIEngineKind { .onDevice }
    private let engineImpl = LocalCleanupEngine()

    public init() {}

    public func cleanup(_ request: CleanupRequest) async throws -> CleanupResult {
        engineImpl.cleanup(request)
    }
}

public struct LocalMeetingAnalysisProvider: MeetingAnalysisProvider {
    public var name: String { "Local Meeting Analyzer" }
    public var engine: AIEngineKind { .onDevice }
    private let analyzer = ExtractiveMeetingAnalyzer()

    public init() {}

    public func analyze(_ request: MeetingAnalysisRequest) async throws -> MeetingAnalysisResult {
        analyzer.analyze(request)
    }

    public func ask(_ request: AskAIRequest) async throws -> AskAIResult {
        analyzer.ask(request)
    }
}

/// Placeholder adapter so the app can swap in WhisperKit without changing the router.
public struct WhisperKitHookEngine: OnDeviceSpeechEngine {
    private let wrapped: OnDeviceSpeechEngine

    public init(wrapped: OnDeviceSpeechEngine = UnavailableOnDeviceSpeechEngine()) {
        self.wrapped = wrapped
    }

    public func transcribe(
        audioFileURL: URL,
        languageCode: String,
        hints: [String],
        requiresOnDevice: Bool
    ) async throws -> TranscriptionResult {
        try await wrapped.transcribe(
            audioFileURL: audioFileURL,
            languageCode: languageCode,
            hints: hints,
            requiresOnDevice: requiresOnDevice
        )
    }
}
