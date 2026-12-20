import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CloudTranscriptionProvider: TranscriptionProvider {
    public var name: String
    public var engine: AIEngineKind { .cloud }
    private let client: OpenAICompatibleClient

    public init(client: OpenAICompatibleClient) {
        self.client = client
        self.name = client.providerName
    }

    public func transcribe(_ request: TranscriptionRequest) async throws -> TranscriptionResult {
        try await client.transcribe(request)
    }
}

public struct CloudCleanupProvider: TextCleanupProvider {
    public var name: String
    public var engine: AIEngineKind { .cloud }
    private let client: OpenAICompatibleClient
    private let local = LocalCleanupEngine()

    public init(client: OpenAICompatibleClient) {
        self.client = client
        self.name = client.providerName
    }

    public func cleanup(_ request: CleanupRequest) async throws -> CleanupResult {
        let dictionary = request.dictionary.map(\.term).joined(separator: ", ")
        let snippets = request.snippets.map { "\($0.triggerPhrase) => \($0.templateText)" }.joined(separator: "\n")
        let tone = (request.context.impliedTone ?? request.tone).displayName
        let system = """
        You clean up dictated speech. Remove filler words, resolve self-corrections, fix stutters, \
        and apply punctuation, paragraphs, and lists. Keep the speaker's meaning. \
        Tone: \(tone). Context: \(request.context.displayName). Language: \(request.languageCode). \
        Personal dictionary terms that must keep their exact spelling: \(dictionary.isEmpty ? "(none)" : dictionary). \
        Voice snippets (replace a spoken trigger with the template):\n\(snippets.isEmpty ? "(none)" : snippets)
        Return only the cleaned text.
        """
        let cleaned = try await client.complete(messages: [
            ChatMessage(role: "system", content: system),
            ChatMessage(role: "user", content: request.rawText)
        ])
        var post = local.deterministicPostPass(cleaned, request: request)
        post.engine = .cloud
        return post
    }
}

public struct CloudMeetingAnalysisProvider: MeetingAnalysisProvider {
    public var name: String
    public var engine: AIEngineKind { .cloud }
    private let client: OpenAICompatibleClient
    private let fallback = ExtractiveMeetingAnalyzer()

    public init(client: OpenAICompatibleClient) {
        self.client = client
        self.name = client.providerName
    }

    public func analyze(_ request: MeetingAnalysisRequest) async throws -> MeetingAnalysisResult {
        let dictionary = request.dictionary.map(\.term).joined(separator: ", ")
        let system = """
        You analyze meeting transcripts. Return JSON with keys: \
        title (string), summary (string), takeaways (string array), \
        actionItems (array of {title, owner, dueDate, sourceExcerpt}), \
        segments (array of {speakerLabel, text, startTime, endTime}). \
        Label speakers as Speaker 1, Speaker 2, etc. Preserve timestamps when present. \
        Dictionary terms: \(dictionary.isEmpty ? "(none)" : dictionary).
        """
        let user = """
        Title: \(request.title)
        Transcript:
        \(request.transcript)
        Segments JSON:
        \(encodeSegments(request.segments))
        """
        do {
            let decoded = try await client.completeJSON(CloudMeetingPayload.self, messages: [
                ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: user)
            ])
            let segments = decoded.segments.enumerated().map { index, segment in
                TranscriptSegmentDTO(
                    speakerLabel: segment.speakerLabel.isEmpty ? "Speaker \((index % 2) + 1)" : segment.speakerLabel,
                    text: segment.text,
                    startTime: segment.startTime,
                    endTime: segment.endTime
                )
            }
            let actions = decoded.actionItems.map {
                ActionItemDTO(
                    title: $0.title,
                    owner: $0.owner,
                    dueDate: parseDate($0.dueDate),
                    sourceExcerpt: $0.sourceExcerpt ?? $0.title
                )
            }
            return MeetingAnalysisResult(
                title: decoded.title.isEmpty ? request.title : decoded.title,
                summary: decoded.summary,
                takeaways: decoded.takeaways,
                actionItems: actions,
                segments: segments.isEmpty ? request.segments : segments,
                engine: .cloud
            )
        } catch {
            var local = fallback.analyze(request)
            local.engine = .onDevice
            return local
        }
    }

    public func ask(_ request: AskAIRequest) async throws -> AskAIResult {
        let corpus = request.meetings.map { meeting in
            """
            MEETING_ID: \(meeting.id.uuidString)
            TITLE: \(meeting.title)
            DATE: \(ISO8601DateFormatter().string(from: meeting.createdAt))
            SUMMARY: \(meeting.summary)
            TRANSCRIPT:
            \(meeting.fullTranscript)
            """
        }.joined(separator: "\n\n----\n\n")

        let system = """
        Answer questions using only the provided meetings. Return JSON with keys: \
        answer (string), citations (array of {meetingID, meetingTitle, excerpt, timestamp}). \
        If the answer is not in the meetings, say so.
        """
        do {
            let decoded = try await client.completeJSON(CloudAskPayload.self, messages: [
                ChatMessage(role: "system", content: system),
                ChatMessage(role: "user", content: "Question: \(request.question)\n\nMeetings:\n\(corpus)")
            ])
            let citations = decoded.citations.compactMap { citation -> AskCitation? in
                guard let id = UUID(uuidString: citation.meetingID) else { return nil }
                return AskCitation(
                    meetingID: id,
                    meetingTitle: citation.meetingTitle,
                    excerpt: citation.excerpt,
                    timestamp: citation.timestamp
                )
            }
            return AskAIResult(answer: decoded.answer, citations: citations, engine: .cloud)
        } catch {
            return fallback.ask(request)
        }
    }

    private func encodeSegments(_ segments: [TranscriptSegmentDTO]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(segments), let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    private func parseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }
}

private struct CloudMeetingPayload: Decodable {
    var title: String
    var summary: String
    var takeaways: [String]
    var actionItems: [CloudAction]
    var segments: [CloudSegment]

    struct CloudAction: Decodable {
        var title: String
        var owner: String?
        var dueDate: String?
        var sourceExcerpt: String?
    }

    struct CloudSegment: Decodable {
        var speakerLabel: String
        var text: String
        var startTime: Double
        var endTime: Double
    }
}

private struct CloudAskPayload: Decodable {
    var answer: String
    var citations: [CloudCitation]

    struct CloudCitation: Decodable {
        var meetingID: String
        var meetingTitle: String
        var excerpt: String
        var timestamp: Double?
    }
}

public enum CloudProviderFactory {
    public static func makeClient(
        settings: FlowVoiceSettings,
        apiKey: String,
        session: URLSession = .shared
    ) -> OpenAICompatibleClient {
        OpenAICompatibleClient(
            config: settings.activeCloudConfig,
            apiKey: apiKey,
            session: session,
            providerName: settings.cloudProvider.displayName
        )
    }
}
