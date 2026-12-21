import SwiftUI
import SwiftData
import FlowVoiceCore

struct MeetingDetailView: View {
    @Bindable var meeting: Meeting
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext

    @State private var question = ""
    @State private var askResult: AskAIResult?
    @State private var transcriptQuery = ""

    var body: some View {
        List {
            if !meeting.processingState.hasPrefix("ready") {
                Section("Processing") {
                    Text(meeting.processingState)
                    if model.processingIDs.contains(meeting.id) {
                        ProgressView()
                    } else if !model.recorder.isRecording {
                        Button(meeting.segments.isEmpty ? "Retry transcription" : "Retry summary") {
                            Task { await model.process(meeting: meeting, in: modelContext) }
                        }
                    }
                }
            }
            Section("Summary") {
                Text(meeting.summary.isEmpty ? "Summary will appear after processing." : meeting.summary)
                if !meeting.takeaways.isEmpty {
                    ForEach(meeting.takeaways, id: \.self) { takeaway in
                        Label(takeaway, systemImage: "checkmark.circle")
                    }
                }
            }

            Section("Action items") {
                if meeting.actionItems.isEmpty {
                    Text("No action items extracted yet.")
                        .foregroundStyle(.secondary)
                }
                ForEach(meeting.actionItems) { item in
                    Toggle(isOn: Binding(
                        get: { item.isCompleted },
                        set: { item.isCompleted = $0; model.saveChanges(modelContext) }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.title)
                            HStack {
                                if let owner = item.owner, !owner.isEmpty {
                                    Text(owner)
                                }
                                if let due = item.dueDate {
                                    Text(due.formatted(date: .abbreviated, time: .omitted))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Transcript") {
                TextField("Search transcript", text: $transcriptQuery)
                ForEach(filteredSegments) { segment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(segment.speakerLabel)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Text(MeetingDTO.formatTimestamp(segment.startTime))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(segment.text)
                    }
                    .padding(.vertical, 4)
                }
                if !meeting.highlights.isEmpty {
                    ForEach(meeting.highlights) { highlight in
                        Label(
                            "Highlight at \(MeetingDTO.formatTimestamp(highlight.timestamp))",
                            systemImage: "bookmark.fill"
                        )
                        .font(.caption)
                    }
                }
            }

            Section("Ask AI") {
                TextField("Ask about this meeting", text: $question)
                Button("Ask") {
                    Task { await ask() }
                }
                .disabled(question.trimmingCharacters(in: .whitespaces).isEmpty)
                if let askResult {
                    Text(askResult.answer)
                    ForEach(askResult.citations) { citation in
                        Text(citation.excerpt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle(meeting.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var filteredSegments: [TranscriptSegment] {
        let segments = meeting.segments.sorted { $0.startTime < $1.startTime }
        let query = transcriptQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return segments }
        return segments.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private func ask() async {
        do {
            askResult = try await model.router.ask(
                AskAIRequest(
                    question: question,
                    meetings: [meeting.dto],
                    dictionary: model.dictionaryEntries()
                )
            )
        } catch {
            model.lastError = error.localizedDescription
        }
    }
}
