import Foundation

public struct AudioPayload: Sendable, Equatable {
    public var fileURL: URL
    public var mimeType: String
    public var fileName: String
    public var durationSeconds: TimeInterval

    public init(
        fileURL: URL,
        mimeType: String = "audio/wav",
        fileName: String? = nil,
        durationSeconds: TimeInterval = 0
    ) {
        self.fileURL = fileURL
        self.mimeType = mimeType
        self.fileName = fileName ?? fileURL.lastPathComponent
        self.durationSeconds = durationSeconds
    }
}

public struct TranscriptionRequest: Sendable {
    public var audio: AudioPayload
    public var languageCode: String?
    public var dictionaryHints: [String]
    public var quietMode: Bool
    public var diarize: Bool

    public init(
        audio: AudioPayload,
        languageCode: String? = nil,
        dictionaryHints: [String] = [],
        quietMode: Bool = false,
        diarize: Bool = false
    ) {
        self.audio = audio
        self.languageCode = languageCode
        self.dictionaryHints = dictionaryHints
        self.quietMode = quietMode
        self.diarize = diarize
    }
}

public struct TranscriptionSegmentResult: Sendable, Hashable, Codable {
    public var text: String
    public var startTime: TimeInterval
    public var endTime: TimeInterval
    public var speakerLabel: String?

    public init(
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval,
        speakerLabel: String? = nil
    ) {
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
        self.speakerLabel = speakerLabel
    }
}

public struct TranscriptionResult: Sendable, Hashable, Codable {
    public var text: String
    public var languageCode: String?
    public var segments: [TranscriptionSegmentResult]
    public var engine: AIEngineKind
    public var providerName: String

    public init(
        text: String,
        languageCode: String? = nil,
        segments: [TranscriptionSegmentResult] = [],
        engine: AIEngineKind,
        providerName: String
    ) {
        self.text = text
        self.languageCode = languageCode
        self.segments = segments
        self.engine = engine
        self.providerName = providerName
    }
}

public struct CleanupRequest: Sendable {
    public var localInstructions = ""
    public var writingMode: WritingMode = .natural
    public var rawText: String
    public var tone: ToneStyle
    public var context: ContextPreset
    public var dictionary: [DictionaryEntryDTO]
    public var snippets: [VoiceSnippetDTO]
    public var languageCode: String

    public init(
        rawText: String,
        tone: ToneStyle,
        context: ContextPreset = .none,
        dictionary: [DictionaryEntryDTO] = [],
        snippets: [VoiceSnippetDTO] = [],
        languageCode: String = "en"
    ) {
        self.rawText = rawText
        self.tone = tone
        self.context = context
        self.dictionary = dictionary
        self.snippets = snippets
        self.languageCode = languageCode
    }
}

public struct CleanupResult: Sendable, Hashable, Codable {
    public var text: String
    public var engine: AIEngineKind
    public var expandedSnippetIDs: [UUID]

    public init(text: String, engine: AIEngineKind, expandedSnippetIDs: [UUID] = []) {
        self.text = text
        self.engine = engine
        self.expandedSnippetIDs = expandedSnippetIDs
    }
}

public struct MeetingAnalysisRequest: Sendable {
    public var title: String
    public var transcript: String
    public var segments: [TranscriptSegmentDTO]
    public var dictionary: [DictionaryEntryDTO]

    public init(
        title: String,
        transcript: String,
        segments: [TranscriptSegmentDTO],
        dictionary: [DictionaryEntryDTO] = []
    ) {
        self.title = title
        self.transcript = transcript
        self.segments = segments
        self.dictionary = dictionary
    }
}

public struct MeetingAnalysisResult: Sendable, Hashable, Codable {
    public var title: String
    public var summary: String
    public var takeaways: [String]
    public var actionItems: [ActionItemDTO]
    public var segments: [TranscriptSegmentDTO]
    public var engine: AIEngineKind

    public init(
        title: String,
        summary: String,
        takeaways: [String],
        actionItems: [ActionItemDTO],
        segments: [TranscriptSegmentDTO],
        engine: AIEngineKind
    ) {
        self.title = title
        self.summary = summary
        self.takeaways = takeaways
        self.actionItems = actionItems
        self.segments = segments
        self.engine = engine
    }
}

public struct AskAIRequest: Sendable {
    public var question: String
    public var meetings: [MeetingDTO]
    public var dictionary: [DictionaryEntryDTO]

    public init(question: String, meetings: [MeetingDTO], dictionary: [DictionaryEntryDTO] = []) {
        self.question = question
        self.meetings = meetings
        self.dictionary = dictionary
    }
}

public struct CloudEndpointConfig: Codable, Hashable, Sendable {
    public var baseURL: String
    public var transcriptionModel: String
    public var chatModel: String

    public init(baseURL: String, transcriptionModel: String, chatModel: String) {
        self.baseURL = baseURL
        self.transcriptionModel = transcriptionModel
        self.chatModel = chatModel
    }

    /// Models OpenAI and Groq have shut down, or will by January 2027. Requests for them fail, so the replacement is used.
    public static func current(_ model: String) -> String {
        switch model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "llama-3.3-70b-versatile", "qwen/qwen3-32b", "meta-llama/llama-4-scout-17b-16e-instruct": return "openai/gpt-oss-120b"
        case "llama-3.1-8b-instant": return "openai/gpt-oss-20b"
        case "qwen/qwen3.6-27b": return "qwen/qwen3.8-27b"
        case "gpt-5-mini", "gpt-5-mini-2025-08-07", "gpt-5-nano", "gpt-5-nano-2025-08-07", "gpt-4o-mini", "gpt-4o-mini-2024-07-18": return "gpt-6-luna"
        default: return model
        }
    }

    public static let customDefault = CloudEndpointConfig(baseURL: "", transcriptionModel: "", chatModel: "")

    /// The part before /chat/completions. Nil when it is not an address that is safe to send a key to.
    public static func address(_ typed: String) -> String? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if !text.contains("://") { text = "https://" + text }
        guard var parts = URLComponents(string: text), parts.scheme?.lowercased() == "https",
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil else { return nil }
        parts.query = nil
        parts.fragment = nil
        guard var url = parts.string else { return nil }
        func trim() { while url.hasSuffix("/") { url.removeLast() } }
        trim()
        for end in ["/chat/completions", "/models"] where url.hasSuffix(end) { url.removeLast(end.count) }
        trim()
        return url
    }

    public static let openAIDefault = CloudEndpointConfig(
        baseURL: "https://api.openai.com/v1",
        transcriptionModel: "gpt-4o-transcribe",
        chatModel: "gpt-6-luna"
    )

    public static let groqDefault = CloudEndpointConfig(
        baseURL: "https://api.groq.com/openai/v1",
        transcriptionModel: "whisper-large-v3-turbo",
        chatModel: "openai/gpt-oss-120b"
    )
}

public enum FlowVoiceAIError: Error, LocalizedError, Sendable, Equatable {
    case offline
    case missingAPIKey
    case cloudOnlyUnavailable(String)
    case onDeviceUnavailable(String)
    case providerFailed(String)
    case invalidAudio
    case emptyTranscript
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .offline:
            return "The device is offline."
        case .missingAPIKey:
            return "The cloud text provider needs its own API key. Check Settings → AI processing. The ElevenLabs key is for speech."
        case .cloudOnlyUnavailable(let reason):
            return "Cloud-only mode cannot continue: \(reason)"
        case .onDeviceUnavailable(let reason):
            return "On-device processing is unavailable: \(reason)"
        case .providerFailed(let reason):
            return reason
        case .invalidAudio:
            return "The recorded audio could not be read."
        case .emptyTranscript:
            return "No speech was detected."
        case .decodingFailed(let reason):
            return "Could not decode the provider response: \(reason)"
        }
    }
}
