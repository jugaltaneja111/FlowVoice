import SwiftUI
import SwiftData
import FlowVoiceCore

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Meeting.createdAt, order: .reverse) private var meetings: [Meeting]

    @State private var search = ""
    @State private var showSearch = false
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
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                HStack {
                    Button { model.showSettings = true } label: {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(FlowTheme.ink)
                            .frame(width: 36, height: 36)
                            .background(.white, in: Circle())
                    }
                    Spacer()
                    Text("Notetaker")
                        .font(.system(size: 17, weight: .semibold))
                    Spacer()
                    HStack(spacing: 8) {
                        circleButton("magnifyingglass") { showSearch.toggle() }
                        circleButton("sparkle") { showAsk = true }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if showSearch {
                            TextField("Search notes", text: $search)
                                .padding(12)
                                .background(.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("COMING UP")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(FlowTheme.secondary)
                                Spacer()
                            }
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
                    .padding(16)
                    .padding(.bottom, 88)
                }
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
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 68, height: 68)
                    .background(isRecording ? Color.red : Color.black, in: Circle())
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
            }
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $showAsk) {
            askSheet
        }
    }

    private func circleButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(FlowTheme.ink)
                .frame(width: 36, height: 36)
                .background(.white, in: Circle())
        }
    }

    private func emptyState(_ title: String, _ subtitle: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 28, weight: .regular, design: .serif))
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(FlowTheme.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private var askSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                TextField("Ask across meetings", text: $askAllQuery)
                    .textFieldStyle(.roundedBorder)
                Button("Ask") { Task { await askAll() } }
                    .buttonStyle(.borderedProminent)
                    .tint(FlowTheme.lavender)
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
}
