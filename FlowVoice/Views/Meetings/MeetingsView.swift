import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import SwiftData
import FlowVoiceCore

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Meeting.createdAt, order: .reverse) private var meetings: [Meeting]

    @Environment(\.horizontalSizeClass) private var width
    @State private var search = ""
    @State private var isRecording = false
    @State private var activeMeeting: Meeting?
    @State private var libraryTab = 0
    @State private var askAllQuery = ""
    @State private var askAllResult: AskAIResult?
    @State private var importing = false
    @State private var confirmImport = false
    @State private var converting = false
    @State private var showAsk = false
    @StateObject private var upcoming = UpcomingMeetings()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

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
                            comingUp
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
                        .background(isRecording ? Color.red : Color.indigo, in: Circle())
                }
                .disabled(converting)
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
                // On iPad the tabs share this bar. There is only room for the microphone switch and the search on the right.
                if width == .regular {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("Import meeting audio", systemImage: "square.and.arrow.down") { confirmImport = true }
                                .disabled(converting || isRecording || model.recorder.isRecording)
                            Button("Ask AI", systemImage: "sparkle") { showAsk = true }
                        } label: {
                            if converting { ProgressView() } else { Image(systemName: "ellipsis") }
                        }
                        .accessibilityLabel("More")
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { confirmImport = true } label: {
                            if converting { ProgressView() } else { Image(systemName: "square.and.arrow.down") }
                        }
                        .disabled(converting || isRecording || model.recorder.isRecording)
                        .accessibilityLabel("Import meeting audio")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showAsk = true } label: {
                            Image(systemName: "sparkle")
                        }
                        .accessibilityLabel("Ask AI")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.settings.recordThroughApp {
                        MicrophoneSwitch(audio: model.audioSession, recorder: model.recorder)
                    }
                }
            }
            .confirmationDialog("Import meeting audio?", isPresented: $confirmImport, titleVisibility: .visible) {
                Button("Choose audio from Files") { importing = true }
            } message: {
                Text("FlowVoice saves a copy and processes it with your current speech and summary settings. Cloud providers may receive audio or text.")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.audio]) { result in
                switch result {
                case .success(let url): Task { await importAudio(url) }
                case .failure(let error): model.lastError = error.localizedDescription
                }
            }
            .onChange(of: scenePhase) { _, phase in if phase == .active { upcoming.refresh() } }
            .task {
                // Finished meetings leave the list.
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(60))
                    upcoming.refresh()
                }
            }
            .sheet(isPresented: $showAsk) {
                askSheet
            }
        }
    }

    @ViewBuilder private var comingUp: some View {
        switch upcoming.access {
        case .fullAccess:
            if upcoming.items.isEmpty {
                FlowCard { Label("No more meetings today or tomorrow", systemImage: "checkmark.circle").font(.headline) }
            }
            ForEach(upcoming.items) { item in
                FlowCard {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.headline).foregroundStyle(FlowTheme.ink).lineLimit(2)
                            Text(time(item)).font(.subheadline).foregroundStyle(FlowTheme.secondary)
                        }
                        HStack {
                            Button("Record", systemImage: "record.circle") { Task { await startMeeting(named: item.title) } }
                                .disabled(isRecording || converting || model.recorder.isRecording)
                            if let link = item.link { Button("Join", systemImage: "video") { openURL(link) } }
                        }.buttonStyle(.bordered).controlSize(.small).tint(.indigo)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        case .notDetermined:
            FlowCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("See your next meetings here").font(.headline)
                    Text("FlowVoice reads the calendars on this iPhone. Events stay on the phone.")
                        .font(.subheadline).foregroundStyle(FlowTheme.secondary)
                    Button("Connect calendar") { Task { await upcoming.connect() } }
                        .buttonStyle(.borderedProminent).tint(.indigo)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            FlowCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Calendar access is off").font(.headline)
                    Button("Open iOS Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
                        .buttonStyle(.bordered).tint(.indigo)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func time(_ item: UpcomingMeetings.Item) -> String {
        if item.start <= Date() { return "Now, until " + item.end.formatted(date: .omitted, time: .shortened) }
        let day = Calendar.current.isDateInToday(item.start) ? "Today" : "Tomorrow"
        return day + ", " + item.start.formatted(date: .omitted, time: .shortened) + " – " + item.end.formatted(date: .omitted, time: .shortened)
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
                    .tint(Color.indigo)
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

    @MainActor
    private func importAudio(_ source: URL) async {
        guard !converting, !model.recorder.isRecording else { return }
        converting = true
        defer { converting = false }
        let output = AudioFileRecorder.makeRecordingURL()
        do {
            let access = source.startAccessingSecurityScopedResource()
            defer { if access { source.stopAccessingSecurityScopedResource() } }
            let asset = AVURLAsset(url: source)
            let duration = try await asset.load(.duration).seconds
            guard duration.isFinite, duration > 0,
                  let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            session.outputURL = output
            session.outputFileType = .m4a
            await session.export()
            guard session.status == .completed else {
                throw session.error ?? CocoaError(.fileReadCorruptFile)
            }
            let meeting = Meeting(title: source.deletingPathExtension().lastPathComponent,
                                  durationSeconds: duration, audioFileName: output.lastPathComponent,
                                  processingState: "Imported", languageCode: model.settings.languageCode)
            modelContext.insert(meeting)
            do { try modelContext.save() } catch {
                modelContext.delete(meeting)
                throw error
            }
            await model.process(meeting: meeting, in: modelContext)
        } catch {
            try? FileManager.default.removeItem(at: output)
            model.lastError = error.localizedDescription
        }
    }

    private func startMeeting(named name: String? = nil) async {
        guard !isRecording, !model.recorder.isRecording else { return }
        let granted = await PermissionService.requestAll()
        guard granted else {
            model.lastError = "Microphone permission is required to record meetings."
            return
        }
        do {
            try model.audioSession.activate(quietMode: false)
            let url = try model.recorder.start(quietMode: false)
            let meeting = Meeting(
                title: name ?? "Meeting \(Date().formatted(date: .abbreviated, time: .shortened))",
                audioFileName: url.lastPathComponent,
                languageCode: model.settings.languageCode
            )
            if name != nil { UpcomingMeetings.keepName(meeting.id) }
            modelContext.insert(meeting)
            model.saveChanges(modelContext)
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
        model.saveChanges(modelContext)
        await model.process(meeting: meeting, in: modelContext)
        activeMeeting = nil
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
