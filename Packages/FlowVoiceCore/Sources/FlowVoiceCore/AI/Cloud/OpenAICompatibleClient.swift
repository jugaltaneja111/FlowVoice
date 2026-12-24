import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ChatMessage: Codable, Sendable {
    public var role: String
    public var content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public struct OpenAICompatibleClient: Sendable {
    public var config: CloudEndpointConfig
    public var apiKey: String
    public var session: URLSession
    public var providerName: String

    public init(
        config: CloudEndpointConfig,
        apiKey: String,
        session: URLSession = .shared,
        providerName: String
    ) {
        self.config = config
        self.apiKey = apiKey
        self.session = session
        self.providerName = providerName
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        let fileData: Data
        do {
            fileData = try Data(contentsOf: request.audio.fileURL)
        } catch {
            throw FlowVoiceAIError.invalidAudio
        }
        guard !fileData.isEmpty else { throw FlowVoiceAIError.invalidAudio }

        let boundary = "FlowVoiceBoundary\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append("\(value)\r\n")
        }

        appendField("model", config.transcriptionModel)
        appendField("response_format", "verbose_json")
        if let language = request.languageCode, !language.isEmpty {
            appendField("language", LanguageCatalog.whisperCode(for: language))
        }
        if !request.dictionaryHints.isEmpty {
            appendField("prompt", request.dictionaryHints.joined(separator: ", "))
        }
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(request.audio.fileName)\"\r\n")
        body.append("Content-Type: \(request.audio.mimeType)\r\n\r\n")
        body.append(fileData)
        body.append("\r\n--\(boundary)--\r\n")

        var urlRequest = URLRequest(url: endpoint("audio/transcriptions"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        urlRequest.httpBody = body
        urlRequest.timeoutInterval = 60

        let (data, response) = try await session.data(for: urlRequest)
        try validate(response: response, data: data)

        if let verbose = try? JSONDecoder().decode(VerboseTranscriptionResponse.self, from: data) {
            let segments = (verbose.segments ?? []).map {
                TranscriptionSegmentResult(
                    text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines),
                    startTime: $0.start ?? 0,
                    endTime: $0.end ?? 0
                )
            }
            let text = verbose.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
            return TranscriptionResult(
                text: text,
                languageCode: verbose.language ?? request.languageCode,
                segments: segments,
                engine: .cloud,
                providerName: providerName
            )
        }

        if let simple = try? JSONDecoder().decode(SimpleTranscriptionResponse.self, from: data) {
            let text = simple.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
            return TranscriptionResult(
                text: text,
                languageCode: request.languageCode,
                segments: [],
                engine: .cloud,
                providerName: providerName
            )
        }

        throw FlowVoiceAIError.decodingFailed("Unexpected transcription payload")
    }

    public func complete(messages: [ChatMessage], temperature: Double = 0.2, whole: Bool = false) async throws -> String {
        var urlRequest = URLRequest(url: endpoint("chat/completions"))
        urlRequest.httpMethod = "POST"
        urlRequest.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        urlRequest.timeoutInterval = 60

        let payload = ChatCompletionRequest(
            model: config.chatModel,
            temperature: Self.acceptsTemperature(config.chatModel) ? temperature : nil,
            messages: messages,
            reasoning_effort: Self.effort(config.chatModel)
        )
        urlRequest.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await session.data(for: urlRequest)
        try validate(response: response, data: data)
        let decoded = try JSONDecoder().decode(ChatCompletionResponse.self, from: data)
        if whole, let reason = decoded.choices.first?.finish_reason, reason != "stop" {
            throw FlowVoiceAIError.decodingFailed("The reply was cut short")
        }
        guard let content = decoded.choices.first?.message.content?.trimmingCharacters(in: .whitespacesAndNewlines),
              !content.isEmpty else {
            throw FlowVoiceAIError.decodingFailed("Empty chat completion")
        }
        return content
    }

    /// OpenAI reasoning models refuse a request that sets a temperature.
    static func acceptsTemperature(_ model: String) -> Bool {
        model.lowercased().range(of: #"^(gpt-([5-9]|\d\d)|o\d)"#, options: .regularExpression) == nil
    }

    /// These models think before answering. A little is enough here, and thinking counts towards the limits.
    static func effort(_ model: String) -> String? {
        let name = model.lowercased()
        if name.hasPrefix("openai/gpt-oss") || name.hasPrefix("gpt-6") { return "low" }
        return name.hasPrefix("qwen/") ? "none" : nil
    }

    public func completeJSON<T: Decodable>(_ type: T.Type, messages: [ChatMessage]) async throws -> T {
        let raw = try await complete(messages: messages, temperature: 0.1)
        let json = extractJSON(from: raw)
        guard let data = json.data(using: .utf8) else {
            throw FlowVoiceAIError.decodingFailed("Chat JSON was not UTF-8")
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw FlowVoiceAIError.decodingFailed(error.localizedDescription)
        }
    }

    private func endpoint(_ path: String) -> URL {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return URL(string: "\(base)/\(path)")!
    }

    private func validate(response: URLResponse, data: Data) throws {
        guard let http = response as? HTTPURLResponse else {
            throw FlowVoiceAIError.providerFailed("Invalid HTTP response from \(providerName).")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw FlowVoiceAIError.providerFailed("\(providerName) HTTP \(http.statusCode): \(body)")
        }
    }

    private func extractJSON(from text: String) -> String {
        if let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}") {
            return String(text[start...end])
        }
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]") {
            return String(text[start...end])
        }
        return text
    }
}

private struct SimpleTranscriptionResponse: Decodable {
    var text: String
}

private struct VerboseTranscriptionResponse: Decodable {
    var text: String
    var language: String?
    var segments: [Segment]?

    struct Segment: Decodable {
        var text: String
        var start: Double?
        var end: Double?
    }
}

private struct ChatCompletionRequest: Encodable {
    var model: String
    var temperature: Double?
    var messages: [ChatMessage]
    var reasoning_effort: String?
}

private struct ChatCompletionResponse: Decodable {
    var choices: [Choice]

    struct Choice: Decodable {
        var message: Message
        var finish_reason: String?
    }

    struct Message: Decodable {
        var content: String?
    }
}

private extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}
