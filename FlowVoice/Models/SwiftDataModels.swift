import Foundation
import SwiftData
import FlowVoiceCore

@Model
final class Meeting {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    var durationSeconds: TimeInterval
    var audioFileName: String?
    var summary: String
    var takeaways: [String]
    var processingState: String
    var languageCode: String
    @Relationship(deleteRule: .cascade, inverse: \TranscriptSegment.meeting)
    var segments: [TranscriptSegment]
    @Relationship(deleteRule: .cascade, inverse: \ActionItem.meeting)
    var actionItems: [ActionItem]
    @Relationship(deleteRule: .cascade, inverse: \MeetingHighlight.meeting)
    var highlights: [MeetingHighlight]

    init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        durationSeconds: TimeInterval = 0,
        audioFileName: String? = nil,
        summary: String = "",
        takeaways: [String] = [],
        processingState: String = "recording",
        languageCode: String = LanguageCatalog.defaultLanguageCode
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.durationSeconds = durationSeconds
        self.audioFileName = audioFileName
        self.summary = summary
        self.takeaways = takeaways
        self.processingState = processingState
        self.languageCode = languageCode
        self.segments = []
        self.actionItems = []
        self.highlights = []
    }

    var dto: MeetingDTO {
        MeetingDTO(
            id: id,
            title: title,
            createdAt: createdAt,
            durationSeconds: durationSeconds,
            summary: summary,
            takeaways: takeaways,
            segments: segments
                .sorted { $0.startTime < $1.startTime }
                .map(\.dto),
            actionItems: actionItems.map(\.dto),
            highlights: highlights.map(\.dto)
        )
    }
}

@Model
final class TranscriptSegment {
    @Attribute(.unique) var id: UUID
    var speakerLabel: String
    var text: String
    var startTime: TimeInterval
    var endTime: TimeInterval
    var meeting: Meeting?

    init(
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

    var dto: TranscriptSegmentDTO {
        TranscriptSegmentDTO(
            id: id,
            speakerLabel: speakerLabel,
            text: text,
            startTime: startTime,
            endTime: endTime
        )
    }
}

@Model
final class ActionItem {
    @Attribute(.unique) var id: UUID
    var title: String
    var owner: String?
    var dueDate: Date?
    var isCompleted: Bool
    var sourceExcerpt: String
    var meeting: Meeting?

    init(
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

    var dto: ActionItemDTO {
        ActionItemDTO(
            id: id,
            title: title,
            owner: owner,
            dueDate: dueDate,
            isCompleted: isCompleted,
            sourceExcerpt: sourceExcerpt
        )
    }
}

@Model
final class MeetingHighlight {
    @Attribute(.unique) var id: UUID
    var timestamp: TimeInterval
    var note: String
    var meeting: Meeting?

    init(id: UUID = UUID(), timestamp: TimeInterval, note: String = "") {
        self.id = id
        self.timestamp = timestamp
        self.note = note
    }

    var dto: MeetingHighlightDTO {
        MeetingHighlightDTO(id: id, timestamp: timestamp, note: note)
    }
}

@Model
final class QuickNote {
    @Attribute(.unique) var id: UUID
    var title: String
    var rawText: String
    var cleanedText: String
    var createdAt: Date
    var durationSeconds: TimeInterval

    init(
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

@Model
final class DictionaryEntry {
    @Attribute(.unique) var id: UUID
    var term: String
    var spokenForms: [String]
    var notes: String
    var createdAt: Date

    init(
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

    var dto: DictionaryEntryDTO {
        DictionaryEntryDTO(id: id, term: term, spokenForms: spokenForms, notes: notes, createdAt: createdAt)
    }
}

@Model
final class VoiceSnippet {
    @Attribute(.unique) var id: UUID
    var triggerPhrase: String
    var templateText: String
    var createdAt: Date

    init(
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

    var dto: VoiceSnippetDTO {
        VoiceSnippetDTO(id: id, triggerPhrase: triggerPhrase, templateText: templateText, createdAt: createdAt)
    }
}

@Model
final class DictationRecord {
    @Attribute(.unique) var id: UUID
    var rawText: String
    var cleanedText: String
    var languageCode: String
    var toneRaw: String
    var engineRaw: String
    var durationSeconds: TimeInterval
    var wordCount: Int
    var createdAt: Date

    init(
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
        self.toneRaw = tone.rawValue
        self.engineRaw = engine.rawValue
        self.durationSeconds = durationSeconds
        self.wordCount = wordCount
        self.createdAt = createdAt
    }

    var tone: ToneStyle { ToneStyle(rawValue: toneRaw) ?? .casual }
    var engine: AIEngineKind { AIEngineKind(rawValue: engineRaw) ?? .onDevice }

    var wordsPerMinute: Double {
        guard durationSeconds > 0 else { return 0 }
        return Double(wordCount) / (durationSeconds / 60)
    }
}
