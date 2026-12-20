import SwiftUI
import SwiftData
import FlowVoiceCore

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Meeting.createdAt, order: .reverse) private var meetings: [Meeting]

    @State private var search = ""
    @State private var isRecording = false
    @State private var activeMeeting: Meeting?
    @State private var askAllQuery = ""
    @State private var askAllResult: AskAIResult?

    private var filtered: [Meeting] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return meetings }
        return meetings.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.summary.localizedCaseInsensitiveContains(query)
                || $0.segments.contains { $0.text.localizedCaseInsensitiveContains(query) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    recorderCard
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                Section("Ask across meetings") {
                    HStack {
                        TextField("What did we decide about launch?", text: $askAllQuery)
                        Button("Ask") {
                            Task { await askAll() }
                        }
                        .disabled(askAllQuery.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    if let askAllResult {
                        Text(askAllResult.answer)
                        ForEach(askAllResult.citations) { citation in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(citation.meetingTitle).font(.caption.weight(.semibold))
                                Text(citation.excerpt).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                Section("Library") {
                    if filtered.isEmpty {
                        Text("Record an in-person meeting to build a private library.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(filtered) { meeting in
                        NavigationLink {
                            MeetingDetailView(meeting: meeting)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(meeting.title).font(.headline)
                                Text("\(meeting.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(formatDuration(meeting.durationSeconds)) · \(meeting.processingState)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
            .searchable(text: $search, prompt: "Search meetings")
            .navigationTitle("Meetings")
        }
    }

    private var recorderCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading) {
                    Text(isRecording ? "Recording meeting" : "Bot-free notetaker")
                        .font(.headline)
                    Text(isRecording ? formatDuration(model.recorder.elapsed) : "Capture the room from this iPhone. No meeting bot required.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                WaveformMeter(level: model.recorder.level, active: isRecording)
                    .frame(width: 72, height: 28)
            }

            if isRecording {
                HStack {
                    Button(model.recorder.isPaused ? "Resume" : "Pause") {
                        if model.recorder.isPaused {
                            model.recorder.resume()
                        } else {
                            model.recorder.pause()
                        }
                    }
                    .buttonStyle(.bordered)
                    Button("Highlight") {
                        addHighlight()
                    }
                    .buttonStyle(.bordered)
                    Spacer()
                    Button("Stop") {
                        Task { await stopMeeting() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            } else {
                Button {
                    Task { await startMeeting() }
                } label: {
                    Label("Record meeting", systemImage: "record.circle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.vertical, 8)
    }

    private func startMeeting() async {
        let granted = await PermissionService.requestAll()
        guard granted else {
            model.lastError = "Microphone permission is required to record meetings."
            return
        }
        do {
            try model.audioSession.activate(quietMode: false)
            let url = try model.recorder.start(quietMode: false)
            let meeting = Meeting(
                title: "Meeting \(Date().formatted(date: .abbreviated, time: .shortened))",
                audioFileName: url.lastPathComponent,
                languageCode: model.settings.languageCode
            )
            modelContext.insert(meeting)
            try? modelContext.save()
            activeMeeting = meeting
            isRecording = true
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func addHighlight() {
        guard let activeMeeting else { return }
        let highlight = MeetingHighlight(timestamp: model.recorder.elapsed, note: "Highlight")
        highlight.meeting = activeMeeting
        activeMeeting.highlights.append(highlight)
        try? modelContext.save()
    }

    private func stopMeeting() async {
        guard let result = model.recorder.stop(), let meeting = activeMeeting else { return }
        isRecording = false
        meeting.durationSeconds = result.duration
        meeting.processingState = "processing"
        try? modelContext.save()
        await process(meeting: meeting, fileURL: result.url)
        activeMeeting = nil
    }

    private func process(meeting: Meeting, fileURL: URL) async {
        do {
            let transcription = try await model.router.transcribe(
                TranscriptionRequest(
                    audio: AudioPayload(fileURL: fileURL, mimeType: "audio/m4a", durationSeconds: meeting.durationSeconds),
                    languageCode: meeting.languageCode,
                    dictionaryHints: model.router.dictionaryHints(from: model.dictionaryEntries())
                )
            )
            let segments: [TranscriptSegmentDTO]
            if transcription.segments.isEmpty {
                segments = [
                    TranscriptSegmentDTO(
                        speakerLabel: "Speaker",
                        text: transcription.text,
                        startTime: 0,
                        endTime: meeting.durationSeconds
                    )
                ]
            } else {
                segments = transcription.segments.map {
                    TranscriptSegmentDTO(
                        speakerLabel: $0.speakerLabel ?? "Speaker",
                        text: $0.text,
                        startTime: $0.startTime,
                        endTime: $0.endTime
                    )
                }
            }
            let analysis = try await model.router.analyzeMeeting(
                MeetingAnalysisRequest(
                    title: meeting.title,
                    transcript: transcription.text,
                    segments: segments,
                    dictionary: model.dictionaryEntries()
                )
            )
            meeting.title = analysis.title
            meeting.summary = analysis.summary
            meeting.takeaways = analysis.takeaways
            meeting.processingState = analysis.engine == .cloud ? "ready · cloud" : "ready · on-device"
            meeting.segments.forEach { modelContext.delete($0) }
            meeting.actionItems.forEach { modelContext.delete($0) }
            for segment in analysis.segments {
                let stored = TranscriptSegment(
                    speakerLabel: segment.speakerLabel,
                    text: segment.text,
                    startTime: segment.startTime,
                    endTime: segment.endTime
                )
                stored.meeting = meeting
                meeting.segments.append(stored)
            }
            for item in analysis.actionItems {
                let stored = ActionItem(
                    title: item.title,
                    owner: item.owner,
                    dueDate: item.dueDate,
                    sourceExcerpt: item.sourceExcerpt
                )
                stored.meeting = meeting
                meeting.actionItems.append(stored)
            }
            try? modelContext.save()
        } catch {
            meeting.processingState = "failed"
            model.lastError = error.localizedDescription
            try? modelContext.save()
        }
    }

    private func askAll() async {
        do {
            askAllResult = try await model.router.ask(
                AskAIRequest(
                    question: askAllQuery,
                    meetings: meetings.map(\.dto),
                    dictionary: model.dictionaryEntries()
                )
            )
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(filtered[index])
        }
        try? modelContext.save()
    }

    private func formatDuration(_ time: TimeInterval) -> String {
        let total = Int(time)
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}

struct WaveformMeter: View {
    var level: Float
    var active: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<8, id: \.self) { index in
                let threshold = Float(index) / 8
                Capsule()
                    .fill(active && level > threshold ? Color.red : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: active ? CGFloat(8 + Int(level * Float(12 + index * 2))) : 8)
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
