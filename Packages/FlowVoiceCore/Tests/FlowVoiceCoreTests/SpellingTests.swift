import XCTest
@testable import FlowVoiceCore

/// The same cases as Learner.Check and Roman.Check in the Windows app.
final class SpellingTests: XCTestCase {
    func testEnglishLetters() {
        let cases = [
            ("भारत १२", "Bharat 12"), ("GST कल तक भेज देना।  मीटिंग कैंसिल करना है", "GST kal tak bhej dena. Meeting cancel karna hai"),
            ("आई थिंक यह बेटर है", "I think yeh better hai"), ("कल एक चिट्ठी आई", "Kal ek chitthi aayi"),
            ("Plain English, v1.5 stays", "Plain English, v1.5 stays"), ("", ""), ("क्", "K"),
        ]
        for (input, expected) in cases { XCTAssertEqual(EnglishLetters.convert(input), expected) }
    }

    /// A dictionary in the "spoken=term" form the Windows app uses.
    private func entries(_ text: String) -> [DictionaryEntryDTO] {
        text.split(separator: "\n").map { line in
            let pair = line.split(separator: "=").map(String.init)
            return DictionaryEntryDTO(term: pair[1], spokenForms: [pair[0]])
        }
    }
    private func written(_ entries: [DictionaryEntryDTO]) -> String {
        SpellingLearner.rules(entries).map { $0.spoken + "=" + $0.term }.joined(separator: "\n")
    }
    private func learn(_ text: String, _ fix: SpellingLearner.Fix, learned: Bool = true) -> (String, SpellingLearner.Lesson?) {
        let list = entries(text)
        guard let lesson = SpellingLearner.lesson(fix, rules: SpellingLearner.rules(list), learned: { _ in learned }) else { return (text, nil) }
        return (written(SpellingLearner.apply(lesson, to: list)), lesson)
    }

    func testWhatIsLearned() throws {
        let cases = [
            ("Send it to nemotrun today.", "Send it to Nemotron today.", "nemotrun=Nemotron"),
            ("Open flow voice now", "Open FlowVoice now", "flow voice=FlowVoice"),
            ("Ask juggle tomorrow", "Ask Jugal tomorrow", "Jugal=Jugal"),
            ("Ask cloud to check", "Ask Claude to check", "Claude=Claude"),
            ("File the udin today", "File the UDIN today", "udin=UDIN"),
            ("नेचर अच्छा है", "nature अच्छा है", "नेचर=nature"),
            ("Tell me why now", "Tell me what now", ""),
            ("Open super base now", "Open Supabase now", "super base=Supabase"),
            ("We reconcile it", "We reconciled it", ""),
            ("Give it to us", "Give it to US", ""),
            ("Pay 1500 by 15 May", "Pay 1800 by 16 May", ""),
            ("Mujhe karna hai", "Mujhe karni hai", ""),
            ("The invoice is ready", "The invoices is ready", ""),
            ("Meet me at noon", "Meet me at noon sharp please", ""),
            ("Meet me at noon", "Totally different words here", ""),
            ("Call Ramesh", "Call Suresh", ""),
        ]
        for (said, edited, expected) in cases {
            var dictionary = ""
            for fix in SpellingLearner.fixes(dictated: said, before: "Hi. \(said) Bye", after: "Hi. \(edited) Bye") ?? [] {
                dictionary = learn(dictionary, fix).0
            }
            XCTAssertEqual(dictionary, expected, said)
        }
        XCTAssertEqual(SpellingLearner.fixes(dictated: "ask nemotrun", before: "Dear all ask nemotrun", after: "Dear everyone ask nemotrun"), [])
    }

    func testDictionaryChanges() throws {
        let swap = SpellingLearner.Fix("nemotrun", "Nemotron")
        XCTAssertEqual(learn("nemotrun=Mine", swap, learned: false).0, "nemotrun=Mine")
        let (changed, lesson) = learn("a=b\nnemotrun=Nemo", swap)
        XCTAssertEqual(changed, "a=b\nnemotrun=Nemotron")
        XCTAssertEqual(written(SpellingLearner.apply(try XCTUnwrap(lesson).undone, to: entries(changed))), "a=b\nnemotrun=Nemo")
        let (forgot, back) = learn("a=b\nnemotrun=Nemotron", .init("Nemotron", "nemotrun"))
        XCTAssertEqual(forgot, "a=b")
        XCTAssertEqual(written(SpellingLearner.apply(try XCTUnwrap(back).undone, to: entries(forgot))), "a=b\nnemotrun=Nemotron")
        XCTAssertEqual(learn("Jugal=Jugal", .init("juggle", "Jugal")).0, "Jugal=Jugal\njuggle=Jugal")
        XCTAssertEqual(learn("Claude=Claude", .init("cloud", "Claude")).0, "Claude=Claude")
        // Other spoken forms and the notes of an entry stay.
        let mine = DictionaryEntryDTO(term: "Nemotron", spokenForms: ["nemo tron"], notes: "model")
        let step = try XCTUnwrap(SpellingLearner.lesson(swap, rules: SpellingLearner.rules([mine]), learned: { _ in false }))
        let after = SpellingLearner.apply(step, to: [mine])
        XCTAssertEqual(after.map(\.spokenForms), [["nemo tron", "nemotrun"]])
        XCTAssertEqual(after.first?.id, mine.id)
        XCTAssertEqual(SpellingLearner.apply(step.undone, to: after), [mine])
    }

    private func play(_ dictated: String, _ looks: [(Double, String)]) -> [SpellingLearner.Fix] {
        let session = SpellingLearner.Session(dictated: dictated)
        return looks.flatMap { session.look($0.1, at: $0.0) } + session.end()
    }
    func testWatching() {
        let swap = SpellingLearner.Fix("nemotrun", "Nemotron")
        let said = "ask nemotrun today", done = "ask Nemotron today"
        XCTAssertEqual(play(said, [(0, said), (1, "ask Nemo today"), (1.2, done), (1.7, done), (1.9, "")]), [swap])
        XCTAssertEqual(play(said, [(0, said), (1, "ask Nemo today"), (1.5, "ask Nemo today"), (1.7, done)]), [])
        XCTAssertEqual(play(said, [(0, said), (1, done), (3, done), (5.1, done), (9, done), (10, "")]), [swap])
        XCTAssertEqual(play(said, [(0, "something else"), (4, "something else"), (5, said), (6, done), (7, done)]), [])
        // The visible part moved: the first word is cut, then a whole sentence is hidden.
        let long = "Send the file to nemotrun today"
        XCTAssertEqual(play(long, [(0, long), (1, "nd the file to nemotrun today"), (2, "nd the file to nemotrun today"), (9, "to nemotrun")]), [])
        XCTAssertEqual(play(long, [(0, long), (1, "Send the file to Nemotron today"), (1.5, "Send the file to Nemotron today"), (2, "nd the file to Nemotron")]), [swap])
        // The word was corrected while only part of the text was visible.
        XCTAssertEqual(play(long, [(0, long), (1, "file to nemotrun"), (2, "file to Nemotron"), (2.6, "file to Nemotron"), (3, "")]), [swap])
        XCTAssertEqual(play(long, [(0, "to nemotrun today"), (0.1, long), (1, "e to Nemotron today"), (2, "e to Nemotron today"), (3, "")]), [swap])
        XCTAssertEqual(play("to nemotrun today", [(0, "to nemotrun today"), (1, "Hi all. to nemotrun today"), (2, "Hi all. to nemotrun today"), (3, "")]), [])
        XCTAssertEqual(SpellingLearner.visible("One. Two three", before: "wo three"), "three")
        XCTAssertEqual(SpellingLearner.visible("One. Two three", before: "Hi One. Two three "), "One. Two three")
    }

    func testInbox() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let inbox = LearnedInbox(root: root)
        XCTAssertTrue(inbox.pending().isEmpty)
        let first = SpellingLearner.Lesson(phrase: "a b", to: "AB", forgotten: false, before: nil)
        try inbox.add(first, now: Date(timeIntervalSince1970: 10))
        try inbox.add(first.undone, now: Date(timeIntervalSince1970: 11))
        XCTAssertEqual(inbox.pending().map(\.lesson), [first, first.undone])
        try inbox.remove(inbox.pending()[0].name)
        XCTAssertEqual(inbox.pending().map(\.lesson), [first.undone])
    }

    /// Set SPELLING_IN and SPELLING_OUT to compare a whole word list with the Windows app.
    func testParityFile() throws {
        let env = ProcessInfo.processInfo.environment
        guard let source = env["SPELLING_IN"], let target = env["SPELLING_OUT"] else { throw XCTSkip("Only run by hand") }
        let lines = try String(contentsOfFile: source, encoding: .utf8).components(separatedBy: "\n")
        try lines.map(EnglishLetters.convert).joined(separator: "\n").write(toFile: target, atomically: true, encoding: .utf8)
    }
}
