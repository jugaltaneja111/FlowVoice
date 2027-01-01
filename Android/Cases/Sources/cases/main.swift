import Foundation
import FlowVoiceCore

// Usage: cases < inputs.txt > answers.jsonl. SharedCases.kt reads the answers in this order.
struct Answer: Encodable { let said: String; let styles: [String]; let after: String; let letters: String; let edits: [Bool] }

let dictionary = [DictionaryEntryDTO(term: "FlowVoice", spokenForms: ["flow voice"]), DictionaryEntryDTO(term: "Jugal", spokenForms: ["jugaal", "juggle"])]
let replies = ["", "I'm sorry, but I can't help with that.", "Please provide the text you'd like me to edit.", "Sure, here is a long list of things that you could do about it today and tomorrow and next week if you like that idea at all.", "OK"]

func style(_ said: String, _ mode: WritingMode, _ tone: ToneStyle, _ letters: Bool = false) -> String {
    let plan = WritingPlan(said, mode: mode, commands: false, englishLetters: letters, tone: tone, context: .none)
    if mode == .verbatim { return plan.text }
    return plan.finish(LocalCleanupEngine().cleanup(plan.request(dictionary: dictionary, snippets: [], language: "en")).text, dictionary: dictionary)
}

let encoder = JSONEncoder()
encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
while let said = readLine() {
    let styles = [ToneStyle.formal, .casual, .veryCasual, .excited].map { style(said, .natural, $0) }
        + [style(said, .natural, .casual, true)]
        + [WritingMode.professional, .chat, .email, .concise, .hinglish, .verbatim].map { style(said, $0, .casual) }
    let after = LocalCleanupEngine().deterministicPostPass(said, request: CleanupRequest(rawText: said, tone: .casual, dictionary: dictionary)).text
    let answer = Answer(said: said, styles: styles, after: after, letters: EnglishLetters.convert(said),
                        edits: (replies + [said, after]).map { CleanReply.isEdit(said, reply: $0) })
    print(String(decoding: try encoder.encode(answer), as: UTF8.self))
}
