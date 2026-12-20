import Foundation

public struct ExtractiveMeetingAnalyzer: Sendable {
    public init() {}

    public func analyze(_ request: MeetingAnalysisRequest) -> MeetingAnalysisResult {
        let segments = labeledSegments(from: request)
        let transcript = segments.map(\.text).joined(separator: " ")
        let sentences = splitSentences(transcript)
        let ranked = rankSentences(sentences)
        let takeaways = Array(ranked.prefix(5))
        let summary = takeaways.prefix(3).joined(separator: " ")
        let actions = extractActionItems(from: sentences)
        let title = request.title.isEmpty ? TextUtilities.autoTitle(from: summary, fallback: "Meeting") : request.title

        return MeetingAnalysisResult(
            title: title,
            summary: summary.isEmpty ? "No summary could be extracted from this recording." : summary,
            takeaways: takeaways,
            actionItems: actions,
            segments: segments,
            engine: .onDevice
        )
    }

    public func ask(_ request: AskAIRequest) -> AskAIResult {
        let queryTokens = tokens(request.question)
        guard !queryTokens.isEmpty else {
            return AskAIResult(answer: "Ask a question about your meetings.", citations: [], engine: .onDevice)
        }

        var scored: [(MeetingDTO, TranscriptSegmentDTO, Double)] = []
        for meeting in request.meetings {
            if meeting.segments.isEmpty {
                let haystack = meeting.fullTranscript + " " + meeting.summary + " " + meeting.title
                let score = overlapScore(queryTokens, tokens(haystack))
                if score > 0 {
                    let excerpt = meeting.summary.isEmpty ? String(haystack.prefix(240)) : meeting.summary
                    scored.append((
                        meeting,
                        TranscriptSegmentDTO(speakerLabel: "Meeting", text: excerpt, startTime: 0, endTime: 0),
                        score
                    ))
                }
            } else {
                for segment in meeting.segments {
                    let score = overlapScore(queryTokens, tokens(segment.text + " " + meeting.title))
                    if score > 0 {
                        scored.append((meeting, segment, score))
                    }
                }
            }
        }

        let top = scored.sorted { $0.2 > $1.2 }.prefix(4)
        if top.isEmpty {
            return AskAIResult(
                answer: "I could not find that in your saved meetings.",
                citations: [],
                engine: .onDevice
            )
        }

        let citations = top.map { meeting, segment, _ in
            AskCitation(
                meetingID: meeting.id,
                meetingTitle: meeting.title,
                excerpt: segment.text,
                timestamp: segment.startTime
            )
        }
        let answer = citations.map { citation in
            let stamp = citation.timestamp.map { MeetingDTO.formatTimestamp($0) } ?? ""
            let prefix = stamp.isEmpty ? citation.meetingTitle : "\(citation.meetingTitle) @ \(stamp)"
            return "\(prefix): \(citation.excerpt)"
        }.joined(separator: "\n\n")

        return AskAIResult(
            answer: "Here is what I found in your meetings:\n\n\(answer)",
            citations: Array(citations),
            engine: .onDevice
        )
    }

    public func search(query: String, meetings: [MeetingDTO]) -> [MeetingDTO] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return meetings }
        return meetings.filter { meeting in
            meeting.title.localizedCaseInsensitiveContains(trimmed)
                || meeting.summary.localizedCaseInsensitiveContains(trimmed)
                || meeting.fullTranscript.localizedCaseInsensitiveContains(trimmed)
                || meeting.actionItems.contains { $0.title.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    private func labeledSegments(from request: MeetingAnalysisRequest) -> [TranscriptSegmentDTO] {
        if !request.segments.isEmpty {
            return request.segments.map { segment in
                var copy = segment
                if copy.speakerLabel.trimmingCharacters(in: .whitespaces).isEmpty {
                    copy.speakerLabel = "Speaker"
                }
                return copy
            }
        }
        let sentences = splitSentences(request.transcript)
        var time: TimeInterval = 0
        return sentences.map { sentence in
            let duration = max(2, Double(TextUtilities.wordCount(sentence)) * 0.4)
            let segment = TranscriptSegmentDTO(
                speakerLabel: "Speaker",
                text: sentence,
                startTime: time,
                endTime: time + duration
            )
            time += duration
            return segment
        }
    }

    private func splitSentences(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func rankSentences(_ sentences: [String]) -> [String] {
        var frequency: [String: Int] = [:]
        for sentence in sentences {
            for token in tokens(sentence) {
                frequency[token, default: 0] += 1
            }
        }
        return sentences.sorted { lhs, rhs in
            score(lhs, frequency: frequency) > score(rhs, frequency: frequency)
        }
    }

    private func score(_ sentence: String, frequency: [String: Int]) -> Double {
        let words = tokens(sentence)
        guard !words.isEmpty else { return 0 }
        let total = words.reduce(0) { $0 + (frequency[$1] ?? 0) }
        return Double(total) / Double(words.count)
    }

    private func extractActionItems(from sentences: [String]) -> [ActionItemDTO] {
        let cues = [
            "action item", "todo", "to do", "follow up", "follow-up", "need to",
            "needs to", "will send", "please send", "assign", "deadline", "by friday",
            "by monday", "next step", "we should", "i will", "we'll", "let's"
        ]
        var items: [ActionItemDTO] = []
        for sentence in sentences {
            let lowered = sentence.lowercased()
            guard cues.contains(where: { lowered.contains($0) }) else { continue }
            items.append(
                ActionItemDTO(
                    title: TextUtilities.sentenceCase(sentence),
                    owner: extractOwner(from: sentence),
                    dueDate: nil,
                    sourceExcerpt: sentence
                )
            )
        }
        return items
    }

    private func extractOwner(from sentence: String) -> String? {
        let pattern = #"(?i)\b([A-Z][a-z]+)\s+(?:will|should|needs to|need to|is going to)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = sentence as NSString
        guard let match = regex.firstMatch(in: sentence, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    private func tokens(_ text: String) -> [String] {
        let stop: Set<String> = [
            "the", "a", "an", "and", "or", "to", "of", "in", "on", "for", "is", "are",
            "was", "were", "be", "with", "that", "this", "it", "as", "at", "by", "from"
        ]
        return TextUtilities.normalizedPhrase(text)
            .split(separator: " ")
            .map(String.init)
            .filter { $0.count > 2 && !stop.contains($0) }
    }

    private func overlapScore(_ query: [String], _ document: [String]) -> Double {
        guard !query.isEmpty, !document.isEmpty else { return 0 }
        let docSet = Set(document)
        let hits = query.filter { docSet.contains($0) }.count
        return Double(hits) / Double(query.count)
    }
}
