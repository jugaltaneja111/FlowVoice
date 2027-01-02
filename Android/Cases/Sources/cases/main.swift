import Foundation
import FlowVoiceCore

// Usage: cases < inputs.txt > answers.jsonl. SharedCases.kt reads the answers in this order.
struct Answer: Encodable { let said: String; let styles: [String]; let after: String; let letters: String; let edits: [Bool]; let snippets: [String]; let commands: [String] }

let dictionary = [DictionaryEntryDTO(term: "FlowVoice", spokenForms: ["flow voice"]), DictionaryEntryDTO(term: "Jugal", spokenForms: ["jugaal", "juggle"])]
let snippets = [VoiceSnippetDTO(triggerPhrase: "my email", templateText: "hello.me@example.com"), VoiceSnippetDTO(triggerPhrase: "my office address", templateText: "12, M.G. Road,\n  Pune um 411001"),
                VoiceSnippetDTO(triggerPhrase: "office", templateText: "the office"), VoiceSnippetDTO(triggerPhrase: "मेरा पता", templateText: "फ्लैट 4, पुणे।")]
let openings = ["Flow email ", "flow, WhatsApp, ", "flow professional: ", "Flow concise. ", "flow hinglish ", "flow verbatim ", "flow new line", "Flow, new paragraph. ", "flow bullet "]

// The notes of a meeting as the iPhone app shares them (SyncedMeeting in AccountSyncSide.swift). Reads what Android wrote and writes it again.
struct SyncedMeeting: Codable {
    let title: String, summary: String, takeaways: [String], language: String, duration: Double
    let segments: [TranscriptSegmentDTO], actions: [ActionItemDTO], highlights: [MeetingHighlightDTO]
}
if CommandLine.arguments.contains("meeting") {
    let meeting = try JSONDecoder().decode(SyncedMeeting.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    print(String(decoding: try encoder.encode(meeting), as: UTF8.self))
    exit(0)
}

// A backup as the iPhone app stores it, before it is encrypted. The rows are the ones in FlowVoice/Models/DataSafetyView.swift, which
// belongs to the app and cannot be built here. checks/archive_form.py makes sure that they stay the same.
struct MeetingRow: Codable {
    let id: UUID
    let title: String
    let createdAt: Date
    let durationSeconds: TimeInterval
    let audioFileName: String?
    let summary: String
    let takeaways: [String]
    let processingState: String
    let languageCode: String
    let segments: [TranscriptSegmentRow]
    let actionItems: [ActionItemRow]
    let highlights: [MeetingHighlightRow]
}
struct TranscriptSegmentRow: Codable {
    let id: UUID
    let speakerLabel: String
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval
}
struct ActionItemRow: Codable {
    let id: UUID
    let title: String
    let owner: String?
    let dueDate: Date?
    let isCompleted: Bool
    let sourceExcerpt: String
}
struct MeetingHighlightRow: Codable {
    let id: UUID
    let timestamp: TimeInterval
    let note: String
}
struct QuickNoteRow: Codable {
    let id: UUID
    let title: String
    let rawText: String
    let cleanedText: String
    let createdAt: Date
    let durationSeconds: TimeInterval
}
struct DictionaryEntryRow: Codable {
    let id: UUID
    let term: String
    let spokenForms: [String]
    let notes: String
    let createdAt: Date
}
struct VoiceSnippetRow: Codable {
    let id: UUID
    let triggerPhrase: String
    let templateText: String
    let createdAt: Date
}
struct DictationRecordRow: Codable {
    let id: UUID
    let rawText: String
    let cleanedText: String
    let languageCode: String
    let toneRaw: String
    let engineRaw: String
    let durationSeconds: TimeInterval
    let wordCount: Int
    let createdAt: Date
}
struct VoiceArchive: Codable {
    let version: Int
    let settings: FlowVoiceSettings
    let recordings: [UUID: Data]
    let meetingRows: [MeetingRow]
    let quickNoteRows: [QuickNoteRow]
    let dictionaryEntryRows: [DictionaryEntryRow]
    let voiceSnippetRows: [VoiceSnippetRow]
    let dictationRecordRows: [DictationRecordRow]
}
if CommandLine.arguments.contains("archive") {
    let archive = try PropertyListDecoder().decode(VoiceArchive.self, from: FileHandle.standardInput.readDataToEndOfFile())
    let s = archive.settings
    FileHandle.standardError.write(Data("version \(archive.version), \(archive.meetingRows.count) meetings, \(archive.quickNoteRows.count) notes, \(archive.dictionaryEntryRows.count) words, \(archive.voiceSnippetRows.count) snippets, \(archive.dictationRecordRows.count) dictations, \(archive.recordings.count) recordings, style \(s.writingMode.rawValue), tone \(s.defaultTone.rawValue), region \(s.elevenLabs.region.rawValue), favourites \(s.favourites.map(\.rawValue))\n".utf8))
    FileHandle.standardOutput.write(try PropertyListEncoder().encode(archive))
    exit(0)
}

// What is learned when one word is corrected to another. LearnerChecks.kt compares its own answers.
if CommandLine.arguments.contains("learn") {
    var words: [String] = [], seen = Set<String>()
    while let said = readLine() { for word in said.split(separator: " ").map(String.init) where seen.insert(word).inserted { words.append(word) } }
    let rules = SpellingLearner.rules(dictionary)
    for (i, word) in words.enumerated() {
        let next = words[(i + 1) % words.count]
        for (from, to) in [(word, next), (next, word), (word, word.uppercased()), (String(word.dropLast()), word), (word + " " + next, word + next)] {
            let lesson = SpellingLearner.lesson(.init(from, to), rules: rules, learned: { $0 == "juggle" })
            print([from, to, lesson.map { $0.message + "|" + $0.phrase } ?? "-"].joined(separator: "\t"))
        }
    }
    exit(0)
}

let replies = ["", "I'm sorry, but I can't help with that.", "Please provide the text you'd like me to edit.", "Sure, here is a long list of things that you could do about it today and tomorrow and next week if you like that idea at all.", "OK"]

func style(_ said: String, _ mode: WritingMode, _ tone: ToneStyle, _ letters: Bool = false, _ snippets: [VoiceSnippetDTO] = [], commands: Bool = false) -> String {
    let plan = WritingPlan(said, mode: mode, commands: commands, englishLetters: letters, tone: tone, context: .none)
    if let exact = plan.commandResult { return exact }
    if plan.mode == .verbatim { return plan.text }
    return plan.finish(LocalCleanupEngine().cleanup(plan.request(dictionary: dictionary, snippets: snippets, language: "en")).text, dictionary: dictionary)
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
while let said = readLine() {
    let styles = [ToneStyle.formal, .casual, .veryCasual, .excited].map { style(said, .natural, $0) }
        + [style(said, .natural, .casual, true)]
        + [WritingMode.professional, .chat, .email, .concise, .hinglish, .verbatim].map { style(said, $0, .casual) }
    let after = LocalCleanupEngine().deterministicPostPass(said, request: CleanupRequest(rawText: said, tone: .casual, dictionary: dictionary)).text
    let answer = Answer(said: said, styles: styles, after: after, letters: EnglishLetters.convert(said),
                        edits: (replies + [said, after]).map { CleanReply.isEdit(said, reply: $0) },
                        snippets: [ToneStyle.formal, .casual, .veryCasual].map { style(said, .natural, $0, false, snippets) }
                            + [LocalCleanupEngine().deterministicPostPass(said, request: CleanupRequest(rawText: said, tone: .casual, dictionary: dictionary, snippets: snippets)).text],
                        commands: openings.map { style($0 + said, .natural, .casual, commands: true) })
    print(String(decoding: try encoder.encode(answer), as: UTF8.self))
}
