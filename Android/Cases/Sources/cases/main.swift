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
