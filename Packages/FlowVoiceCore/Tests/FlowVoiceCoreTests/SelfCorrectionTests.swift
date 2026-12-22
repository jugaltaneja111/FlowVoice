import XCTest
@testable import FlowVoiceCore

final class SelfCorrectionTests: XCTestCase {
    private let resolver = SelfCorrectionResolver()

    /// Ordinary uses of the marker words. Losing any of this text is data loss.
    func testOrdinarySentencesAreUnchanged() {
        for text in [
            "The invoice total is 45,000 rupees and it is due on Friday. I am sorry for the delay in sending the documents",
            "Please file the return by Monday and wait for my confirmation before you pay",
            "I reviewed the balance sheet and it actually looks fine to me overall",
            "I would rather file it on Monday than wait until Friday",
            "The correction is already in the revised return we sent yesterday",
            "You know what I mean",
            "You know what I mean now",
            "That is what I meant",
            "What I meant was the second invoice",
            "There is no wait time today",
            "Please make that change today",
            "I am sorry",
            "Sorry I missed your call on Friday",
            "I paid 500 and actually 300 was due",
            "Take bus 5 wait 10 minutes and call me",
            "Come on Monday, actually Tuesday works better for the client",
            "Can you scratch that idea",
            "The meeting is on Friday. Actually, I will send the agenda tomorrow",
            "कल मीटिंग है actually मुझे देर होगी तो आप शुरू कर देना"
        ] {
            XCTAssertEqual(resolver.resolve(text), text)
        }
    }

    func testClearCorrectionsStillApply() {
        for (input, expected) in [
            ("let's meet at 5... actually 6pm", "let's meet at 6pm"),
            ("let's meet at 5 pm actually 6 pm", "let's meet at 6 pm"),
            ("meet at 5 sorry 6 and bring the file", "meet at 6 and bring the file"),
            ("send it on Monday, sorry, Tuesday", "send it on Tuesday"),
            ("send it to John I mean Jane", "send it to Jane"),
            ("send it to John, sorry, Jane, by Friday", "send it to Jane, by Friday"),
            ("order two, make that three", "order three"),
            ("Let's cancel it, no wait, keep it", "Let's keep it"),
            ("send the file to John, no wait, send the draft to Jane today", "send the draft to Jane today")
        ] {
            XCTAssertEqual(resolver.resolve(input), expected)
        }
    }

    func testCorrectionsNeverReachEarlierSentences() {
        XCTAssertEqual(
            resolver.resolve("The total is 500. Meet at 5, actually 6. Bring the file."),
            "The total is 500. Meet at 6. Bring the file."
        )
        XCTAssertEqual(resolver.resolve("Call Ravi. Buy milk. Scratch that. Buy eggs."), "Call Ravi. Buy eggs.")
        XCTAssertEqual(resolver.resolve("Call Ravi. Buy milk scratch that"), "Call Ravi.")
        XCTAssertEqual(resolver.resolve("buy milk scratch that buy eggs"), "buy eggs")
        XCTAssertEqual(resolver.resolve("Pay Rs. 4.5 lakh. Meet at 5, actually 6"), "Pay Rs. 4.5 lakh. Meet at 6")
    }

    func testFullCleanupKeepsBothSentences() {
        let result = LocalCleanupEngine().cleanup(CleanupRequest(
            rawText: "The invoice is due on Friday. I am sorry for the delay in sending the documents", tone: .casual))
        XCTAssertTrue(result.text.contains("due on Friday"))
        XCTAssertTrue(result.text.contains("sorry for the delay"))
    }
}
