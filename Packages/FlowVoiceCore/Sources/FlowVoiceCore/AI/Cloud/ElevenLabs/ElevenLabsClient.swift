import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public final class ElevenLabsClient: @unchecked Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func testConnection(apiKey: String, region: ElevenLabsRegion) async throws -> String {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw FlowVoiceAIError.missingAPIKey }
        do {
            let user = try await getJSON(url: ElevenLabsProtocol.userURL(region: region), apiKey: key)
            if let object = try JSONSerialization.jsonObject(with: user) as? [String: Any] {
                if let subscription = object["subscription"] as? [String: Any],
                   let tier = subscription["tier"] as? String {
                    return "Connected · \(tier)"
                }
                if object["user_id"] != nil || object["xi_api_key"] != nil {
                    return "Connected"
                }
            }
            return "Connected"
        } catch {
            _ = try await listModels(apiKey: key, region: region)
            return "Connected"
        }
    }

    public func listModels(apiKey: String, region: ElevenLabsRegion) async throws -> [ElevenLabsDiscoveredModel] {
        let data = try await getJSON(url: ElevenLabsProtocol.modelsURL(region: region), apiKey: apiKey)
        return try ElevenLabsProtocol.parseModelsResponse(data)
    }

    public func transcribeBatch(
        settings: ElevenLabsSettings,
        apiKey: String,
        fileURL: URL,
        mimeType: String,
        languageCode: String?,
        diarize: Bool,
        keyterms: [String]
    ) async throws -> TranscriptionResult {
        let fileData = try Data(contentsOf: fileURL)
        guard !fileData.isEmpty else { throw FlowVoiceAIError.invalidAudio }
        let request = ElevenLabsProtocol.makeBatchRequest(
            settings: settings,
            apiKey: apiKey,
            fileData: fileData,
            fileName: fileURL.lastPathComponent,
            mimeType: mimeType,
            languageCode: languageCode,
            diarize: diarize,
            keyterms: keyterms
        )
        let (data, response) = try await session.data(for: request)
        try Self.throwIfNeeded(data: data, response: response)
        return try ElevenLabsProtocol.parseBatchResponse(data)
    }

    private func getJSON(url: URL, apiKey: String) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(apiKey, forHTTPHeaderField: ElevenLabsProtocol.apiKeyHeader)
        request.timeoutInterval = 20
        let (data, response) = try await session.data(for: request)
        try Self.throwIfNeeded(data: data, response: response)
        return data
    }

    static func throwIfNeeded(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw FlowVoiceAIError.providerFailed("ElevenLabs HTTP \(http.statusCode): \(body.prefix(240))")
        }
    }
}

public final class ElevenLabsRealtimeSession: @unchecked Sendable {
    public var onPartial: ((String) -> Void)?
    public var onCommitted: ((String) -> Void)?
    public var onError: ((String) -> Void)?

    private let session: URLSession
    private var task: URLSessionWebSocketTask?
    private let stateQueue = DispatchQueue(label: "flowvoice.elevenlabs.realtime")
    private var committed: [String] = []
    private var latestPartial = ""
    private var closed = false
    private var receiveLoopStarted = false

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public var assembledTranscript: String {
        stateQueue.sync { assembledTranscriptUnlocked() }
    }

    public func connect(url: URL, apiKey: String) async throws {
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: ElevenLabsProtocol.apiKeyHeader)
        let task = session.webSocketTask(with: request)
        self.task = task
        task.resume()
        startReceiveLoop()
        stateQueue.sync { receiveLoopStarted = true }
        try await waitForSessionStart()
    }

    public func sendPCM(_ pcm: Data) async throws {
        guard !pcm.isEmpty else { return }
        try await send(ElevenLabsProtocol.audioChunkMessage(pcm: pcm, commit: false))
    }

    public func commit() async throws {
        try await send(ElevenLabsProtocol.commitMessage())
    }

    public func finish(timeout: TimeInterval = 4) async throws -> String {
        try await commit()
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let snapshotState = stateQueue.sync { (!committed.isEmpty, assembledTranscriptUnlocked()) }
            if snapshotState.0, !snapshotState.1.isEmpty {
                close()
                return snapshotState.1
            }
            try await Task.sleep(nanoseconds: 80_000_000)
        }
        let fallback = assembledTranscript
        close()
        if fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw FlowVoiceAIError.emptyTranscript
        }
        return fallback
    }

    public func close() {
        stateQueue.sync { closed = true }
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
    }

    private func waitForSessionStart() async throws {
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            let state = stateQueue.sync { (receiveLoopStarted, closed) }
            if state.0 { return }
            if state.1 { throw FlowVoiceAIError.providerFailed("ElevenLabs realtime session closed before it started.") }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        // Some hosts start transcribing without a distinct session_started wait; continue anyway.
    }

    private func startReceiveLoop() {
        Task { [weak self] in
            guard let self else { return }
            while true {
                let snapshot = self.stateQueue.sync { (self.task, self.closed) }
                guard let task = snapshot.0, !snapshot.1 else { return }
                do {
                    let message = try await task.receive()
                    self.handle(message)
                } catch {
                    let alreadyClosed = self.stateQueue.sync { self.closed }
                    if !alreadyClosed {
                        self.onError?(error.localizedDescription)
                    }
                    return
                }
            }
        }
    }

    private func handle(_ message: URLSessionWebSocketTask.Message) {
        let data: Data?
        switch message {
        case .string(let string):
            data = string.data(using: .utf8)
        case .data(let payload):
            data = payload
        @unknown default:
            data = nil
        }
        guard let data, let event = try? ElevenLabsProtocol.parseRealtimeEvent(from: data) else { return }
        if event.messageType == "session_started" {
            stateQueue.sync { receiveLoopStarted = true }
            return
        }
        if event.isPartial {
            let preview = stateQueue.sync { () -> String in
                latestPartial = event.text
                receiveLoopStarted = true
                return assembledTranscriptUnlocked()
            }
            if !event.text.isEmpty {
                onPartial?(preview)
            }
            return
        }
        if event.isCommitted {
            let preview = stateQueue.sync { () -> String in
                if !event.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    committed.append(event.text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                latestPartial = ""
                return assembledTranscriptUnlocked()
            }
            onCommitted?(preview)
            return
        }
        if event.isError {
            onError?(event.error ?? event.messageType)
        }
    }

    private func send(_ string: String) async throws {
        guard let task else { throw FlowVoiceAIError.providerFailed("ElevenLabs realtime socket is closed.") }
        try await task.send(.string(string))
    }

    private func assembledTranscriptUnlocked() -> String {
        let committedText = committed.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if latestPartial.isEmpty { return committedText }
        if committedText.isEmpty { return latestPartial }
        return committedText + " " + latestPartial
    }
}

public struct ElevenLabsTranscriptionProvider: TranscriptionProvider {
    public var name: String { "ElevenLabs" }
    public var engine: AIEngineKind { .cloud }
    private let client: ElevenLabsClient
    private let settings: ElevenLabsSettings
    private let apiKey: String
    private let diarize: Bool

    public init(client: ElevenLabsClient, settings: ElevenLabsSettings, apiKey: String, diarize: Bool) {
        self.client = client
        self.settings = settings
        self.apiKey = apiKey
        self.diarize = diarize
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        try await client.transcribeBatch(
            settings: settings,
            apiKey: apiKey,
            fileURL: request.audio.fileURL,
            mimeType: request.audio.mimeType,
            languageCode: request.languageCode,
            diarize: diarize || request.diarize,
            keyterms: request.dictionaryHints
        )
    }
}
