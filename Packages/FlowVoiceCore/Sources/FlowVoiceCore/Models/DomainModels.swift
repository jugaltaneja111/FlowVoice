import Foundation

public enum ToneStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case formal
    case casual
    case veryCasual
    case excited

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .formal: return "Formal."
        case .casual: return "Casual"
        case .veryCasual: return "very casual"
        case .excited: return "Excited!"
        }
    }

    public var subtitle: String {
        switch self {
        case .formal: return "Caps + Punctuation"
        case .casual: return "Caps + Less punctuation"
        case .veryCasual: return "no caps, no punctuation"
        case .excited: return "Caps + Punctuation"
        }
    }

    public var previewText: String {
        switch self {
        case .formal:
            return "Hey, are you free for lunch tomorrow?\nLet's do 12 if that works for you."
        case .casual:
            return "Hey, are you free for lunch tomorrow?\nLet's do 12 if that works for you"
        case .veryCasual:
            return "hey are you free for lunch tomorrow?\nlet's do 12 if that works for you"
        case .excited:
            return "Hey, are you free for lunch tomorrow?\nLet's do 12 if that works for you!"
        }
    }

    public var cleanupInstruction: String {
        switch self {
        case .formal:
            return "Style Formal.: Use sentence capitalization and full punctuation, including a trailing period. Expand contractions. Keep a professional, complete-sentence tone."
        case .casual:
            return "Style Casual: Use sentence capitalization and light punctuation. Keep a conversational tone. Do not add a trailing period unless the speaker asked a question or used an exclamation."
        case .veryCasual:
            return "Style very casual: Use no capitalization and almost no punctuation. Keep question marks when the speaker asked a question. Write like a casual chat message."
        case .excited:
            return "Style Excited!: Use sentence capitalization and full punctuation. Prefer exclamation marks when the speaker sounds enthusiastic. Keep the energy without adding new facts."
        }
    }
}

public enum ContextPreset: String, Codable, CaseIterable, Sendable, Identifiable {
    case none
    case email
    case chat
    case notes

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "Default"
        case .email: return "Email"
        case .chat: return "Chat"
        case .notes: return "Notes"
        }
    }

    public var impliedTone: ToneStyle? {
        switch self {
        case .none: return nil
        case .email: return .formal
        case .chat: return .veryCasual
        case .notes: return .casual
        }
    }
}

public enum HybridMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case auto
    case cloudOnly
    case onDeviceOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .auto: return "Auto"
        case .cloudOnly: return "Cloud Only"
        case .onDeviceOnly: return "On-Device Only"
        }
    }
}

public enum CloudProviderKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case openai
    case groq
    /// Any service with the same interface as OpenAI, at an address the person enters.
    case custom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .openai: return "OpenAI"
        case .groq: return "Groq"
        case .custom: return "Custom"
        }
    }
}

public enum AIEngineKind: String, Codable, Sendable {
    case cloud
    case onDevice
}

public struct DictionaryEntryDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var term: String
    public var spokenForms: [String]
    public var notes: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        term: String,
        spokenForms: [String] = [],
        notes: String = "",
        createdAt: Date = Date()
    ) {
        self.id = id
        self.term = term
        self.spokenForms = spokenForms
        self.notes = notes
        self.createdAt = createdAt
    }

    public var allForms: [String] {
        var forms = spokenForms
        forms.append(term)
        return forms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

public struct VoiceSnippetDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var triggerPhrase: String
    public var templateText: String
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        triggerPhrase: String,
        templateText: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.triggerPhrase = triggerPhrase
        self.templateText = templateText
        self.createdAt = createdAt
    }
}

public struct DictationRecordDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var rawText: String
    public var cleanedText: String
    public var languageCode: String
    public var tone: ToneStyle
    public var engine: AIEngineKind
    public var durationSeconds: TimeInterval
    public var wordCount: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        rawText: String,
        cleanedText: String,
        languageCode: String,
        tone: ToneStyle,
        engine: AIEngineKind,
        durationSeconds: TimeInterval,
        wordCount: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.rawText = rawText
        self.cleanedText = cleanedText
        self.languageCode = languageCode
        self.tone = tone
        self.engine = engine
        self.durationSeconds = durationSeconds
        self.wordCount = wordCount
        self.createdAt = createdAt
    }

    public var wordsPerMinute: Double {
        guard durationSeconds > 0 else { return 0 }
        return Double(wordCount) / (durationSeconds / 60.0)
    }
}

public struct TranscriptSegmentDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var speakerLabel: String
    public var text: String
    public var startTime: TimeInterval
    public var endTime: TimeInterval

    public init(
        id: UUID = UUID(),
        speakerLabel: String,
        text: String,
        startTime: TimeInterval,
        endTime: TimeInterval
    ) {
        self.id = id
        self.speakerLabel = speakerLabel
        self.text = text
        self.startTime = startTime
        self.endTime = endTime
    }
}

public struct ActionItemDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var owner: String?
    public var dueDate: Date?
    public var isCompleted: Bool
    public var sourceExcerpt: String

    public init(
        id: UUID = UUID(),
        title: String,
        owner: String? = nil,
        dueDate: Date? = nil,
        isCompleted: Bool = false,
        sourceExcerpt: String = ""
    ) {
        self.id = id
        self.title = title
        self.owner = owner
        self.dueDate = dueDate
        self.isCompleted = isCompleted
        self.sourceExcerpt = sourceExcerpt
    }
}

public struct MeetingHighlightDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var timestamp: TimeInterval
    public var note: String

    public init(id: UUID = UUID(), timestamp: TimeInterval, note: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.note = note
    }
}

public struct MeetingDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var createdAt: Date
    public var durationSeconds: TimeInterval
    public var summary: String
    public var takeaways: [String]
    public var segments: [TranscriptSegmentDTO]
    public var actionItems: [ActionItemDTO]
    public var highlights: [MeetingHighlightDTO]

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval = 0,
        summary: String = "",
        takeaways: [String] = [],
        segments: [TranscriptSegmentDTO] = [],
        actionItems: [ActionItemDTO] = [],
        highlights: [MeetingHighlightDTO] = []
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.summary = summary
        self.takeaways = takeaways
        self.segments = segments
        self.actionItems = actionItems
        self.highlights = highlights
    }

    public var fullTranscript: String {
        segments.map { segment in
            let stamp = Self.formatTimestamp(segment.startTime)
            return "[\(stamp)] \(segment.speakerLabel): \(segment.text)"
        }.joined(separator: "\n")
    }

    public static func formatTimestamp(_ time: TimeInterval) -> String {
        let total = Int(time.rounded())
        let minutes = total / 60
        let seconds = total % 60
        return String(format: "%02d:%02d", minutes, seconds)
    }
}

public struct QuickNoteDTO: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var title: String
    public var rawText: String
    public var cleanedText: String
    public var createdAt: Date
    public var durationSeconds: TimeInterval

    public init(
        id: UUID = UUID(),
        title: String,
        rawText: String,
        cleanedText: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval = 0
    ) {
        self.id = id
        self.title = title
        self.rawText = rawText
        self.cleanedText = cleanedText
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
    }
}

public struct AskCitation: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var meetingID: UUID
    public var meetingTitle: String
    public var excerpt: String
    public var timestamp: TimeInterval?

    public init(
        id: UUID = UUID(),
        meetingID: UUID,
        meetingTitle: String,
        excerpt: String,
        timestamp: TimeInterval? = nil
    ) {
        self.id = id
        self.meetingID = meetingID
        self.meetingTitle = meetingTitle
        self.excerpt = excerpt
        self.timestamp = timestamp
    }
}

public struct AskAIResult: Codable, Hashable, Sendable {
    public var answer: String
    public var citations: [AskCitation]
    public var engine: AIEngineKind

    public init(answer: String, citations: [AskCitation], engine: AIEngineKind) {
        self.answer = answer
        self.citations = citations
        self.engine = engine
    }
}

public enum MinutesStyle: String, CaseIterable {
    case general = "General", client = "Client meeting", audit = "Audit discussion"
    case tax = "Tax consultation", team = "Team meeting", board = "Board meeting"

    public var prompts: String {
        switch self {
        case .general: return ""
        case .client: return "Client priorities\n\nAgreed deliverables"
        case .audit: return "Evidence reviewed\n\nOutstanding queries"
        case .tax: return "Facts and assumptions\n\nFiling deadlines"
        case .team: return "Blockers\n\nNext milestones"
        case .board: return "Attendance and quorum\n\nResolutions and votes"
        }
    }
}

public extension MeetingDTO {
    func minutes(_ style: MinutesStyle, transcript: Bool) -> String {
        var parts = [title, style.rawValue + " · " + createdAt.formatted(), summary]
        if !takeaways.isEmpty { parts.append("Key points\n" + takeaways.joined(separator: "\n")) }
        if !style.prompts.isEmpty { parts.append(style.prompts) }
        let tasks = actionItems.map { item in
            let due = item.dueDate?.formatted(date: .abbreviated, time: .omitted)
            return (item.isCompleted ? "[x] " : "[ ] ") +
                [item.title, item.owner, due].compactMap { $0 }.joined(separator: " · ")
        }
        if !tasks.isEmpty { parts.append("Follow-up\n" + tasks.joined(separator: "\n")) }
        if transcript { parts.append("Transcript\n" + fullTranscript) }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }
}

// A minimal WordprocessingML package using stored ZIP entries.
public enum MinutesDocument {
    public static func word(_ text: String) -> Data {
        let ns = "http://schemas.openxmlformats.org/"
        let paragraphs = text.components(separatedBy: "\n").map { line in
            let clean = String(line.unicodeScalars.filter { $0.value >= 32 && $0.value != 65534 && $0.value != 65535 })
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return "<w:p><w:r><w:t xml:space=\"preserve\">\(clean)</w:t></w:r></w:p>"
        }.joined()
        let files = [
            ("[Content_Types].xml", "<Types xmlns=\"\(ns)package/2006/content-types\"><Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/><Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/></Types>"),
            ("_rels/.rels", "<Relationships xmlns=\"\(ns)package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(ns)officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            ("word/document.xml", "<w:document xmlns:w=\"\(ns)wordprocessingml/2006/main\"><w:body>\(paragraphs)</w:body></w:document>")
        ]
        func le(_ n: Int, _ bytes: Int = 2) -> Data {
            Data((0..<bytes).map { UInt8(truncatingIfNeeded: n >> (8 * $0)) })
        }
        var data = Data(), directory = Data()
        for (path, xml) in files {
            let name = Data(path.utf8), body = Data(xml.utf8)
            var crc = UInt32.max
            for byte in body {
                crc ^= UInt32(byte)
                for _ in 0..<8 { crc = (crc >> 1) ^ (crc & 1 == 1 ? 0xedb88320 : 0) }
            }
            var header = le(20) + le(0, 6) + le(33)
            header += le(Int(~crc), 4)
            header += le(body.count, 4) + le(body.count, 4)
            header += le(name.count) + le(0)
            directory += le(0x02014b50, 4) + le(20) + header
            directory += Data(repeating: 0, count: 10) + le(data.count, 4) + name
            data += le(0x04034b50, 4) + header + name + body
        }
        let offset = data.count
        data += directory
        data += le(0x06054b50, 4) + le(0, 4) + le(files.count) + le(files.count)
        data += le(directory.count, 4) + le(offset, 4) + le(0)
        return data
    }
}
