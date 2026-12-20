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
    @State private var libraryTab = 0
    @State private var askAllQuery = ""
    @State private var askAllResult: AskAIResult?
    @State private var showAsk = false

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
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("COMING UP")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(FlowTheme.secondary)
                            FlowCard {
                                Label("All set for the day", systemImage: "checkmark.circle")
                                    .font(.headline)
                            }
                        }

                        Picker("Library", selection: $libraryTab) {
                            Text("Past").tag(0)
                            Text("Shared with me").tag(1)
                        }
                        .pickerStyle(.segmented)

                        if libraryTab == 1 {
                            emptyState("Nothing shared yet", "Notes shared with you will appear here.")
                        } else if filtered.isEmpty {
                            emptyState("No past notes yet", "Your past notes will appear here.")
                        } else {
                            ForEach(filtered) { meeting in
                                NavigationLink {
                                    MeetingDetailView(meeting: meeting)
                                } label: {
                                    FlowCard {
                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(meeting.title)
                                                .font(.headline)
                                                .foregroundStyle(FlowTheme.ink)
                                            Text(meeting.summary.isEmpty ? meeting.processingState : meeting.summary)
                                                .font(.subheadline)
                                                .foregroundStyle(FlowTheme.secondary)
                                                .lineLimit(3)
                                            Text(meeting.createdAt.formatted(date: .abbreviated, time: .shortened))
                                                .font(.caption)
                                                .foregroundStyle(FlowTheme.secondary)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }

                Button {
                    Task {
                        if isRecording {
                            await stopMeeting()
                        } else {
                            await startMeeting()
                        }
                    }
                } label: {
                    Image(systemName: isRecording ? "stop.fill" : "record.circle")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 60, height: 60)
                        .background(isRecording ? Color.red : Color.black, in: Circle())
                }
                .padding(.bottom, 20)
                .safeAreaPadding(.bottom)
            }
            .background(FlowScreenBackground())
            .navigationTitle("Notetaker")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Search notes")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    FlowToolbarMenuButton { model.showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAsk = true } label: {
                        Image(systemName: "sparkle")
                    }
                    .accessibilityLabel("Ask AI")
                }
            }
            .sheet(isPresented: $showAsk) {
                askSheet
            }
        }
    }

    private func emptyState(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.title2.weight(.semibold))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(FlowTheme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
    }

    private var askSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Ask across meetings", text: $askAllQuery)
                    .textFieldStyle(.roundedBorder)
                Button("Ask") { Task { await askAll() } }
                    .buttonStyle(.borderedProminent)
                    .tint(FlowTheme.ink)
                if let askAllResult {
                    Text(askAllResult.answer)
                    ForEach(askAllResult.citations) { citation in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(citation.meetingTitle).font(.caption.weight(.semibold))
                            Text(citation.excerpt).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer()
            }
            .padding()
            .navigationTitle("Ask AI")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showAsk = false }
                }
            }
        }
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
                    dictionaryHints: model.router.dictionaryHints(from: model.dictionaryEntries()),
                    diarize: model.settings.elevenLabs.speakerDiarizationInNotetaker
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
}
