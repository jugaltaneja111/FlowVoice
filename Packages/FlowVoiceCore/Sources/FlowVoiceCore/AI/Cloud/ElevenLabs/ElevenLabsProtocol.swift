import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct ElevenLabsWord: Codable, Hashable, Sendable {
    public var text: String
    public var start: Double?
    public var end: Double?
    public var type: String?
    public var speakerID: String?

    enum CodingKeys: String, CodingKey {
        case text, start, end, type
        case speakerID = "speaker_id"
    }
}

public struct ElevenLabsTranscriptResponse: Codable, Hashable, Sendable {
    public var languageCode: String?
    public var languageProbability: Double?
    public var text: String
    public var words: [ElevenLabsWord]?

    enum CodingKeys: String, CodingKey {
        case languageCode = "language_code"
        case languageProbability = "language_probability"
        case text
        case words
    }
}

public struct ElevenLabsRealtimeEvent: Equatable, Sendable {
    public var messageType: String
    public var text: String
    public var error: String?
    public var sessionID: String?

    public init(messageType: String, text: String = "", error: String? = nil, sessionID: String? = nil) {
        self.messageType = messageType
        self.text = text
        self.error = error
        self.sessionID = sessionID
    }

    public var isPartial: Bool { messageType == "partial_transcript" }
    public var isCommitted: Bool {
        messageType == "committed_transcript" || messageType == "committed_transcript_with_timestamps"
    }
    public var isError: Bool {
        if error != nil { return true }
        let errors: Set<String> = [
            "error", "auth_error", "quota_exceeded", "rate_limited", "commit_throttled",
            "unaccepted_terms", "queue_overflow", "resource_exhausted",
            "session_time_limit_exceeded", "input_error", "invalid_request",
            "chunk_size_exceeded", "insufficient_audio_activity", "transcriber_error"
        ]
        return errors.contains(messageType)
    }
}

public enum ElevenLabsProtocol {
    public static let apiKeyHeader = "xi-api-key"

    public static func userURL(region: ElevenLabsRegion) -> URL {
        URL(string: "\(region.httpsBaseURL)/v1/user")!
    }

    public static func modelsURL(region: ElevenLabsRegion) -> URL {
        URL(string: "\(region.httpsBaseURL)/v1/models")!
    }

    public static func batchURL(region: ElevenLabsRegion) -> URL {
        URL(string: "\(region.httpsBaseURL)/v1/speech-to-text")!
    }

    public static func realtimeURL(
        settings: ElevenLabsSettings,
        languageCode: String?,
        keyterms: [String]
    ) -> URL {
        var components = URLComponents(string: "\(settings.region.websocketBaseURL)/v1/speech-to-text/realtime")!
        var items: [URLQueryItem] = [
            URLQueryItem(name: "model_id", value: settings.resolvedRealtimeModelID),
            URLQueryItem(name: "audio_format", value: "pcm_16000"),
            URLQueryItem(name: "commit_strategy", value: "manual")
        ]
        if settings.removeFillerWords {
            items.append(URLQueryItem(name: "no_verbatim", value: "true"))
        }
        if let language = iso6391(from: languageCode) {
            items.append(URLQueryItem(name: "language_code", value: language))
        }
        if settings.usePersonalDictionaryAsKeyterms {
            for term in sanitizedKeyterms(keyterms) {
                items.append(URLQueryItem(name: "keyterms", value: term))
            }
        }
        components.queryItems = items
        return components.url!
    }

    public static func audioChunkMessage(pcm: Data, commit: Bool, sampleRate: Int = 16_000) -> String {
        let payload: [String: Any] = [
            "message_type": "input_audio_chunk",
            "audio_base_64": pcm.base64EncodedString(),
            "commit": commit,
            "sample_rate": sampleRate
        ]
        let data = try! JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        return String(data: data, encoding: .utf8)!
    }

    public static func commitMessage(sampleRate: Int = 16_000) -> String {
        audioChunkMessage(pcm: Data(), commit: true, sampleRate: sampleRate)
    }

    public static func parseRealtimeEvent(from data: Data) throws -> ElevenLabsRealtimeEvent {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FlowVoiceAIError.decodingFailed("Realtime event was not a JSON object")
        }
        return parseRealtimeEvent(object)
    }

    public static func parseRealtimeEvent(from string: String) throws -> ElevenLabsRealtimeEvent {
        guard let data = string.data(using: .utf8) else {
            throw FlowVoiceAIError.decodingFailed("Realtime event was not UTF-8")
        }
        return try parseRealtimeEvent(from: data)
    }

    public static func parseRealtimeEvent(_ object: [String: Any]) -> ElevenLabsRealtimeEvent {
        let type = (object["message_type"] as? String) ?? (object["error"] != nil ? "error" : "unknown")
        let text = (object["text"] as? String) ?? ""
        let error = (object["error"] as? String) ?? (object["message"] as? String)
        let session = object["session_id"] as? String
        return ElevenLabsRealtimeEvent(messageType: type, text: text, error: error, sessionID: session)
    }

    public static func parseBatchResponse(_ data: Data) throws -> TranscriptionResult {
        let decoded = try JSONDecoder().decode(ElevenLabsTranscriptResponse.self, from: data)
        let text = decoded.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
        return TranscriptionResult(
            text: text,
            languageCode: decoded.languageCode,
            segments: diarizedSegments(from: decoded),
            engine: .cloud,
            providerName: "ElevenLabs"
        )
    }

    public static func diarizedSegments(from response: ElevenLabsTranscriptResponse) -> [TranscriptionSegmentResult] {
        guard let words = response.words, !words.isEmpty else {
            return [
                TranscriptionSegmentResult(
                    text: response.text,
                    startTime: 0,
                    endTime: 0,
                    speakerLabel: nil
                )
            ]
        }
        var segments: [TranscriptionSegmentResult] = []
        var currentSpeaker: String?
        var currentText = ""
        var start: Double = 0
        var end: Double = 0

        func flush() {
            let trimmed = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            segments.append(
                TranscriptionSegmentResult(
                    text: trimmed,
                    startTime: start,
                    endTime: end,
                    speakerLabel: speakerLabel(from: currentSpeaker)
                )
            )
            currentText = ""
        }

        for word in words {
            let token = word.text
            if word.type == "spacing" {
                currentText += token
                continue
            }
            let speaker = word.speakerID
            if currentText.isEmpty {
                currentSpeaker = speaker
                start = word.start ?? 0
            } else if speaker != currentSpeaker, speaker != nil, currentSpeaker != nil {
                flush()
                currentSpeaker = speaker
                start = word.start ?? end
            }
            if currentText.isEmpty {
                currentText = token
            } else if token.first?.isPunctuation == true {
                currentText += token
            } else {
                currentText += (currentText.hasSuffix(" ") || currentText.hasSuffix("\n") ? "" : " ") + token
            }
            end = word.end ?? end
        }
        flush()
        return segments
    }

    public static func speakerLabel(from speakerID: String?) -> String? {
        guard let speakerID, !speakerID.isEmpty else { return nil }
        if speakerID.lowercased().hasPrefix("speaker_") {
            let suffix = speakerID.dropFirst("speaker_".count)
            if let index = Int(suffix) {
                return "Speaker \(index + 1)"
            }
        }
        return speakerID.replacingOccurrences(of: "_", with: " ").capitalized
    }

    public static func parseModelsResponse(_ data: Data) throws -> [ElevenLabsDiscoveredModel] {
        if let list = try? JSONDecoder().decode([ElevenLabsDiscoveredModel].self, from: data) {
            return list
        }
        struct Wrapper: Decodable { var models: [ElevenLabsDiscoveredModel] }
        if let wrapped = try? JSONDecoder().decode(Wrapper.self, from: data) {
            return wrapped.models
        }
        throw FlowVoiceAIError.decodingFailed("Could not decode ElevenLabs models")
    }

    public static func multipartBody(
        fileData: Data,
        fileName: String,
        mimeType: String,
        modelID: String,
        languageCode: String?,
        noVerbatim: Bool,
        diarize: Bool,
        keyterms: [String],
        boundary: String
    ) -> Data {
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n")
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
            body.append("\(value)\r\n")
        }
        body.append("--\(boundary)\r\n")
        body.append("Content-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\n")
        body.append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(fileData)
        body.append("\r\n")
        appendField("model_id", modelID)
        // Otherwise a pause can come back as "[Laughs]".
        appendField("tag_audio_events", "false")
        if let language = iso6391(from: languageCode) {
            appendField("language_code", language)
        }
        if noVerbatim {
            appendField("no_verbatim", "true")
        }
        if diarize {
            appendField("diarize", "true")
            appendField("timestamps_granularity", "word")
        }
        for term in sanitizedKeyterms(keyterms) {
            appendField("keyterms", term)
        }
        body.append("--\(boundary)--\r\n")
        return body
    }

    public static func makeBatchRequest(
        settings: ElevenLabsSettings,
        apiKey: String,
        fileData: Data,
        fileName: String,
        mimeType: String,
        languageCode: String?,
        diarize: Bool,
        keyterms: [String],
        boundary: String = "FlowVoiceBoundary\(UUID().uuidString.replacingOccurrences(of: "-", with: ""))"
    ) -> URLRequest {
        var request = URLRequest(url: batchURL(region: settings.region))
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: apiKeyHeader)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = multipartBody(
            fileData: fileData,
            fileName: fileName,
            mimeType: mimeType,
            modelID: settings.resolvedBatchModelID,
            languageCode: languageCode,
            noVerbatim: settings.removeFillerWords,
            diarize: diarize,
            keyterms: settings.usePersonalDictionaryAsKeyterms ? keyterms : [],
            boundary: boundary
        )
        request.timeoutInterval = 120
        return request
    }

    public static func sanitizedKeyterms(_ terms: [String]) -> [String] {
        var result: [String] = []
        var total = 0
        for term in terms {
            let cleaned = term
                .replacingOccurrences(of: "[<>{}\\[\\]\\\\]", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, cleaned.count <= 50 else { continue }
            let words = cleaned.split(separator: " ")
            guard words.count <= 5 else { continue }
            if result.count >= 100 { break }
            if total + cleaned.count > 1000 { break }
            result.append(cleaned)
            total += cleaned.count
        }
        return result
    }

    public static func iso6391(from languageCode: String?) -> String? {
        guard let languageCode, !languageCode.isEmpty else { return nil }
        let lowered = languageCode.lowercased()
        if lowered == "auto" { return nil }
        return String(lowered.split(separator: "-").first ?? Substring(lowered))
    }
}

private extension Data {
    mutating func append(_ string: String) {
        if let data = string.data(using: .utf8) {
            append(data)
        }
    }
}
