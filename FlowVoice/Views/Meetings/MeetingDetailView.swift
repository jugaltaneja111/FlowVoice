import SwiftUI
import AVFoundation
import UniformTypeIdentifiers
import CoreText
import SwiftData
import FlowVoiceCore

struct MeetingDetailView: View {
    @Bindable var meeting: Meeting
    @StateObject private var hold = SyncHold()
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext

    @State private var question = ""
    @State private var askResult: AskAIResult?
    @State private var transcriptQuery = ""

    @State private var player: AVAudioPlayer?
    @State private var position = 0.0
    @State private var playing = false
    @State private var speaker = ""
    @State private var replacement = ""
    @State private var renaming = false
    @State private var editing: ActionItem?
    @State private var adding = false
    @State private var exporting = false
    @State private var redoing = false

    var body: some View {
        List {
            if meeting.audioFileName != nil && meeting.processingState != "recording" {
                Section {
                    HStack {
                        Button {
                            if playing { player?.pause(); playing = false }
                            else { play(position) }
                        } label: {
                            Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill").font(.title)
                        }.buttonStyle(.borderless).accessibilityLabel(playing ? "Pause" : "Play")
                        Slider(value: Binding(get: { position }, set: {
                            position = $0
                            player?.currentTime = $0
                        }), in: 0...max(1, meeting.durationSeconds))
                        Text(MeetingDTO.formatTimestamp(position)).monospacedDigit().font(.caption)
                    }.disabled(model.recorder.isRecording)
                }
            }
            if !meeting.processingState.hasPrefix("ready") {
                Section(isFromElsewhere ? "From another device" : "Processing") {
                    Text(isFromElsewhere ? "The recording stays on the device that made it. To transcribe it again, open the meeting there. The new transcript then appears here." : meeting.processingState)
                    if model.processingIDs.contains(meeting.id) {
                        ProgressView()
                    } else if !model.recorder.isRecording {
                        Button(meeting.segments.isEmpty ? "Retry transcription" : isFromElsewhere ? "Create summary" : "Retry summary") {
                            Task { await model.process(meeting: meeting, in: modelContext) }
                        }
                    }
                }
            }
            Section("Summary") {
                Text(!meeting.summary.isEmpty ? meeting.summary : isFromElsewhere ? "No summary yet." : "Summary will appear after processing.")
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
                if meeting.processingState.hasPrefix("ready") {
                    Button("Add follow-up", systemImage: "plus") { adding = true }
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
                    .swipeActions {
                        Button("Edit") { editing = item }.tint(.indigo)
                    }
                    .contextMenu { Button("Edit follow-up") { editing = item } }
                }
            }

            Section("Transcript") {
                TextField("Search transcript", text: $transcriptQuery)
                ForEach(filteredSegments) { segment in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Button(segment.speakerLabel) {
                                speaker = segment.speakerLabel
                                replacement = speaker
                                renaming = true
                            }.buttonStyle(.borderless)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            Button(MeetingDTO.formatTimestamp(segment.startTime)) { play(segment.startTime) }
                                .buttonStyle(.borderless)
                                .disabled(meeting.audioFileName == nil || model.recorder.isRecording)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Text(segment.text)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(playing && position >= segment.startTime && position < segment.endTime ? Color.indigo.opacity(0.14) : Color(uiColor: .secondarySystemGroupedBackground))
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
        .toolbar {
            if canTranscribeAgain {
                Menu {
                    Button("Transcribe again…", systemImage: "arrow.clockwise") { redoing = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("More")
            }
            Button("Minutes", systemImage: "square.and.arrow.up") { exporting = true }
        }
        .confirmationDialog("Transcribe this recording again?", isPresented: $redoing, titleVisibility: .visible) {
            Button("Transcribe again") {
                player?.stop()
                playing = false
                Task { await model.process(meeting: meeting, in: modelContext, again: true) }
            }
        } message: {
            Text("The new transcript replaces this one, with the speaker names, summary and action items. With ElevenLabs you are charged for the audio again. If it fails, the current transcript stays.")
        }
        .sheet(isPresented: $exporting) { MinutesEditor(meeting: meeting.dto) }
        .sheet(isPresented: $adding) { FollowUpEditor(meeting: meeting, item: nil) }
        .sheet(item: $editing) { FollowUpEditor(meeting: meeting, item: $0) }
        .alert("Rename speaker throughout transcript", isPresented: $renaming) {
            TextField("Name", text: $replacement)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                for segment in meeting.segments where segment.speakerLabel == speaker {
                    segment.speakerLabel = replacement.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                model.saveChanges(modelContext)
            }.disabled(replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .onDisappear { player?.stop(); playing = false }
        .task(id: playing) {
            while playing, let audio = player, !Task.isCancelled {
                position = audio.currentTime
                if !audio.isPlaying { playing = false; break }
                try? await Task.sleep(for: .milliseconds(200))
            }
        }
        .navigationTitle(meeting.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// PC recordings never sync, so this phone has only the text.
    private var isFromElsewhere: Bool { meeting.audioFileName == nil && meeting.processingState == "Transcript from another device" }

    private var canTranscribeAgain: Bool {
        guard let name = meeting.audioFileName, !meeting.segments.isEmpty, !model.recorder.isRecording,
              !model.processingIDs.contains(meeting.id) else { return false }
        return FileManager.default.fileExists(atPath: AudioFileRecorder.directory.appendingPathComponent(name).path)
    }

    private func play(_ time: Double) {
        guard !model.recorder.isRecording, let name = meeting.audioFileName,
              name == (name as NSString).lastPathComponent else { return }
        do {
            if player == nil {
                player = try AVAudioPlayer(contentsOf: AudioFileRecorder.directory.appendingPathComponent(name))
            }
            guard let player else { return }
            player.currentTime = time >= player.duration ? 0 : time
            playing = player.play()
            if !playing { model.lastError = "Playback unavailable. Check your audio output." }
        } catch { model.lastError = error.localizedDescription }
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

private struct FollowUpEditor: View {
    let meeting: Meeting
    let item: ActionItem?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var model: AppModel
    @State private var title = ""
    @State private var owner = ""
    @State private var deadline = Date()
    @State private var dated = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("Action", text: $title, axis: .vertical)
                TextField("Owner", text: $owner)
                Toggle("Set due date", isOn: $dated)
                if dated { DatePicker("Due", selection: $deadline, displayedComponents: .date) }
            }
            .navigationTitle("Follow-up")
            .onAppear {
                title = item?.title ?? ""
                owner = item?.owner ?? ""
                if let date = item?.dueDate { deadline = date; dated = true }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let action = item ?? ActionItem(title: title)
                        action.title = title
                        action.owner = owner.isEmpty ? nil : owner
                        action.dueDate = dated ? deadline : nil
                        if item == nil { meeting.actionItems.append(action) }
                        model.saveChanges(context)
                        dismiss()
                    }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

private struct MinutesFile: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var bytes: Data
    init(bytes: Data) { self.bytes = bytes }
    init(configuration: ReadConfiguration) throws { bytes = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: bytes)
    }
}

private struct MinutesEditor: View {
    let meeting: MeetingDTO
    @Environment(\.dismiss) private var dismiss
    @State private var style = MinutesStyle.general
    @State private var draft = ""
    @State private var transcript = false
    @State private var file = MinutesFile(bytes: Data())
    @State private var format = UTType.pdf
    @State private var saving = false
    @State private var failure = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Template", selection: $style) {
                        ForEach(MinutesStyle.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }.disabled(draft != meeting.minutes(style, transcript: false))
                    .onChange(of: style) { _, value in draft = meeting.minutes(value, transcript: false) }
                    TextEditor(text: $draft).frame(minHeight: 240)
                } footer: {
                    Text("Choose a template before editing. Edits apply only to this export and are discarded on close.")
                }
                Toggle("Append full transcript", isOn: $transcript)
                Button("Save PDF") { save(word: false) }
                Button("Save Word document") { save(word: true) }
                if !failure.isEmpty { Text(failure).foregroundStyle(.red) }
            }
            .navigationTitle("Meeting minutes")
            .toolbar { Button("Close") { dismiss() } }
            .task { if draft.isEmpty { draft = meeting.minutes(style, transcript: false) } }
            .fileExporter(isPresented: $saving, document: file, contentType: format, defaultFilename: "Minutes") {
                if case .failure(let error) = $0 { failure = error.localizedDescription }
            }
        }
    }

    private func save(word: Bool) {
        let text = draft + (transcript ? "\n\nTranscript\n" + meeting.fullTranscript : "")
        format = word ? (UTType(filenameExtension: "docx") ?? .data) : .pdf
        file = MinutesFile(bytes: word ? MinutesDocument.word(text) : pdf(text))
        saving = true
    }

    private func pdf(_ text: String) -> Data {
        let frame = CGRect(x: 0, y: 0, width: 595, height: 842)
        let path = CGPath(rect: frame.insetBy(dx: 46, dy: 50), transform: nil)
        let body = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.black])
        let setter = CTFramesetterCreateWithAttributedString(body)
        return UIGraphicsPDFRenderer(bounds: frame).pdfData { renderer in
            var offset = 0
            repeat {
                renderer.beginPage()
                let context = renderer.cgContext
                context.saveGState()
                context.translateBy(x: 0, y: frame.height)
                context.scaleBy(x: 1, y: -1)
                let page = CTFramesetterCreateFrame(setter, CFRangeMake(offset, 0), path, nil)
                CTFrameDraw(page, context)
                context.restoreGState()
                let length = CTFrameGetVisibleStringRange(page).length
                guard length > 0 else { break }
                offset += length
            } while offset < body.length
        }
    }
}
