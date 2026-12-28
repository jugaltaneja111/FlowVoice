import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import FlowVoiceCore

final class CleanReplyTests: XCTestCase {
    private let request = "can you please check why the windows version keeps giving me this error and help me with that"

    func testEditsAreKept() {
        for (said, reply) in [
            ("um can you please check why the windows version keeps giving me this error", "Can you please check why the Windows version keeps giving me this error?"),
            ("bhai file jaldi bhejo kal last date hai", "Please file jaldi bhejo, kal last date hai."),
            ("कल मीटिंग है और फाइल भेज दो", "Kal meeting hai, aur file bhej do."),
            ("sorry i can't help with that today", "I'm sorry, but I can't help with that today."),
            ("please provide the text of the agreement", "Please provide the text of the agreement."),
            ("send file", "Please send the file."), ("yes", "Yes."),
            ("we need bank statement sales register purchase register by friday", "Hello,\n\nWe need the following by Friday:\n- Bank statement\n- Sales register\n- Purchase register")
        ] { XCTAssertTrue(CleanReply.isEdit(said, reply: reply), reply) }
    }

    func testAnswersAreRefused() {
        for reply in ["I’m sorry, but I can’t help with that.",
                      "No dictation text was provided to edit. Please supply the text you’d like me to revise.",
                      "To resolve it, restart your computer, update drivers, then reinstall the application from its original source.",
                      "I cannot assist with this request."] {
            XCTAssertFalse(CleanReply.isEdit(request, reply: reply), reply)
        }
        XCTAssertFalse(CleanReply.isEdit("कल आना", reply: "I’m sorry, but I can’t help with that.", sameWords: false))
        XCTAssertTrue(CleanReply.isEdit("कल मीटिंग है और फाइल भेज दो", reply: "There is a meeting tomorrow, send the file.", sameWords: false))
    }

    func testSnippetsCountAsTheirWords() {
        let address = "Flat 12, Green Residency, Second Cross Road, Near City Park, Sector 45, Example Town, Example State 100001, landmark opposite the old post office building"
        var input = CleanupRequest(rawText: "send it to my address", tone: .casual)
        XCTAssertFalse(CleanReply.isEdit(input, reply: "Send it to " + address + "."))
        input.snippets = [VoiceSnippetDTO(triggerPhrase: "my address", templateText: address)]
        XCTAssertTrue(CleanReply.isEdit(input, reply: "Send it to " + address + "."))
    }

    func testAppleReplyIsCheckedAndUnwrapped() {
        let input = CleanupRequest(rawText: request, tone: .casual)
        XCTAssertNil(DirectAppleCleanup.validatedOutput(request: input, candidate: "I’m sorry, but I can’t help with that."))
        XCTAssertEqual(DirectAppleCleanup.validatedOutput(request: CleanupRequest(rawText: "hello there", tone: .casual), candidate: "<transcript>Hello there.</transcript>"), "Hello there.")
    }

    func testCloudAnswerIsReplacedByOwnWords() {
        let provider = CloudCleanupProvider.self
        let input = CleanupRequest(rawText: request, tone: .casual)
        let answered = provider.result("I’m sorry, but I can’t help with that.", for: input)
        XCTAssertEqual(answered, LocalCleanupEngine().cleanup(input))
        XCTAssertTrue(answered.text.lowercased().contains("windows version"))
        let edited = provider.result("<transcript>\nCan you please check why the Windows version keeps giving me this error, and help me with that?\n</transcript>", for: input)
        XCTAssertEqual(edited.engine, .cloud)
        XCTAssertTrue(edited.text.hasPrefix("Can you please check"))
    }
}
