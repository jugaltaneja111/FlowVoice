import XCTest
@testable import FlowVoiceCore

final class MeetingAnalyzerTests: XCTestCase {
    func testExtractsSummaryAndActionItemsOffline() {
        let analyzer = ExtractiveMeetingAnalyzer()
        let request = MeetingAnalysisRequest(
            title: "Launch sync",
            transcript: "We reviewed the launch plan. Priya will send the revised deck by Friday. The beta looks stable. We need to follow up with design on the empty state.",
            segments: [
                TranscriptSegmentDTO(speakerLabel: "Speaker 1", text: "We reviewed the launch plan.", startTime: 0, endTime: 4),
                TranscriptSegmentDTO(speakerLabel: "Speaker 2", text: "Priya will send the revised deck by Friday.", startTime: 4, endTime: 9),
                TranscriptSegmentDTO(speakerLabel: "Speaker 1", text: "The beta looks stable.", startTime: 9, endTime: 12),
                TranscriptSegmentDTO(speakerLabel: "Speaker 2", text: "We need to follow up with design on the empty state.", startTime: 12, endTime: 18)
            ]
        )
        let result = analyzer.analyze(request)
        XCTAssertEqual(result.engine, .onDevice)
        XCTAssertFalse(result.summary.isEmpty)
        XCTAssertFalse(result.takeaways.isEmpty)
        XCTAssertTrue(result.actionItems.contains { $0.title.localizedCaseInsensitiveContains("Priya") || $0.title.localizedCaseInsensitiveContains("follow up") })
    }

    func testAskAIFindsCitedExcerpt() {
        let meeting = MeetingDTO(
            title: "Launch sync",
            summary: "Discussed beta stability",
            segments: [
                TranscriptSegmentDTO(speakerLabel: "Speaker 1", text: "The beta looks stable after the hotfix.", startTime: 12, endTime: 16)
            ]
        )
        let result = ExtractiveMeetingAnalyzer().ask(
            AskAIRequest(question: "Is the beta stable?", meetings: [meeting])
        )
        XCTAssertFalse(result.citations.isEmpty)
        XCTAssertEqual(result.citations.first?.meetingTitle, "Launch sync")
        XCTAssertTrue(result.answer.localizedCaseInsensitiveContains("beta"))
    }

    func testSearchMatchesTranscript() {
        let meetings = [
            MeetingDTO(title: "Launch sync", summary: "beta", segments: [
                TranscriptSegmentDTO(speakerLabel: "A", text: "hotfix landed", startTime: 0, endTime: 1)
            ]),
            MeetingDTO(title: "Hiring", summary: "pipeline")
        ]
        let hits = ExtractiveMeetingAnalyzer().search(query: "hotfix", meetings: meetings)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Launch sync")
    }
}

extension MeetingAnalyzerTests {
    func testMinutesPrivacyAndOwnership() {
        let segment = TranscriptSegmentDTO(speakerLabel: "Sam", text: "Private remark", startTime: 2, endTime: 5)
        let meeting = MeetingDTO(title: "Review", segments: [segment], actionItems: [ActionItemDTO(title: "Check", owner: "Pat")])
        let brief = meeting.minutes(.audit, transcript: false)
        XCTAssertTrue(brief.contains("Evidence reviewed"))
        XCTAssertTrue(brief.contains("Check · Pat"))
        XCTAssertFalse(brief.contains("Private remark"))
        XCTAssertTrue(meeting.minutes(.team, transcript: true).contains("[00:02] Sam: Private remark"))
    }

    func testWordArchive() {
        let data = MinutesDocument.word("A & <B>")
        XCTAssertTrue(data.starts(with: [80, 75, 3, 4]))
        XCTAssertNotNil(data.range(of: Data("A &amp; &lt;B&gt;".utf8)))
        XCTAssertEqual(Array(data.suffix(22).prefix(4)), [80,75,5,6])
    }
}
