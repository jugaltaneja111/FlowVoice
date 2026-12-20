import Foundation

public protocol TranscriptionProvider: Sendable {
    var name: String { get }
    var engine: AIEngineKind { get }
    func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult
}

public protocol TextCleanupProvider: Sendable {
    var name: String { get }
    var engine: AIEngineKind { get }
    func cleanup(_ request: CleanupRequest) async throws -> CleanupResult
}

public protocol MeetingAnalysisProvider: Sendable {
    var name: String { get }
    var engine: AIEngineKind { get }
    func analyze(_ request: MeetingAnalysisRequest) async throws -> MeetingAnalysisResult
    func ask(_ request: AskAIRequest) async throws -> AskAIResult
}

public protocol NetworkStatusProviding: Sendable {
    var isOnline: Bool { get }
}

public struct StaticNetworkStatus: NetworkStatusProviding {
    public var isOnline: Bool
    public init(isOnline: Bool) {
        self.isOnline = isOnline
    }
}

public protocol OnDeviceSpeechEngine: Sendable {
    func transcribe(audioFileURL: URL, languageCode: String, hints: [String], requiresOnDevice: Bool) async throws -> TranscriptionResult
}

/// Drop-in hook for a future WhisperKit (or similar) engine.
public protocol WhisperKitSpeechEngine: OnDeviceSpeechEngine {}

public struct UnavailableOnDeviceSpeechEngine: OnDeviceSpeechEngine {
    public init() {}

    public func transcribe(
        audioFileURL: URL,
        languageCode: String,
        hints: [String],
        requiresOnDevice: Bool
    ) async throws -> TranscriptionResult {
        throw FlowVoiceAIError.onDeviceUnavailable("No on-device speech engine is registered.")
    }
}
