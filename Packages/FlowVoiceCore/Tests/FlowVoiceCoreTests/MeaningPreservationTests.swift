import XCTest
@testable import FlowVoiceCore

/// Local cleanup may tidy speech. It must never change values, terms or facts.
final class MeaningPreservationTests: XCTestCase {
    private func clean(_ text: String, _ tone: ToneStyle = .casual) -> String {
        LocalCleanupEngine().cleanup(CleanupRequest(rawText: text, tone: tone)).text
    }

    func testOrdinaryDictationIsUnchanged() {
        for text in [
            "Pay 45,000 at 10:30 and 4.5 lakh later",
            "Due on 15-12-2026",
            "Assessment year 2026-27",
            "He is a non-resident and needs an e-way bill",
            "Apply for re-registration",
            "Mail me at office@example.com",
            "The pipe is 5 mm wide",
            "It takes one or two days",
            "File one return and two appeals",
            "The first notice came in May and the second notice came in June",
            "Do you know the due date for this return",
            "I like the second draft better",
            "It looks like the portal is down",
            "What kind of return is this",
            "This is a kind of penalty",
            "The period of limitation ends in March",
            "The transition period is over",
            "Please extend the notice period",
            "They started a new line of business",
            "Put a comma after the name",
            "He had had enough time",
            "Pay 500 500 times",
            "This is very very urgent",
            "यह बहुत बहुत जरूरी है",
            "I am sorry for the delay in sending the documents"
        ] {
            XCTAssertEqual(clean(text), text)
        }
    }

    func testVeryCasualKeepsValues() {
        XCTAssertEqual(clean("Pay 45,000 at 10:30, then 4.5 lakh on 15-12-2026.", .veryCasual),
                       "pay 45,000 at 10:30 then 4.5 lakh on 15-12-2026")
    }

    func testFormalKeepsValues() {
        XCTAssertEqual(clean("the fee is 4.5 lakh. we paid it at 10:30", .formal), "The fee is 4.5 lakh. We paid it at 10:30.")
    }

    func testCleanupStillTidies() {
        XCTAssertEqual(clean("um the the meeting is uh ready"), "The meeting is ready")
        XCTAssertEqual(clean("b-b-but th-the file is ready"), "But the file is ready")
        XCTAssertEqual(clean("it was, like, too late"), "It was, too late")
        XCTAssertEqual(clean("it's kind of late"), "It's late")
        XCTAssertEqual(clean("send it to John, I mean, Jane"), "Send it to Jane")
        XCTAssertEqual(clean("hello comma world period"), "Hello, world")
        XCTAssertEqual(clean("dear sir new line please pay"), "Dear sir\nPlease pay")
        XCTAssertEqual(clean("is it filed question mark"), "Is it filed?")
        XCTAssertEqual(clean("number one buy milk number two call Sam"), "1. Buy milk\n2. Call Sam")
    }
}
