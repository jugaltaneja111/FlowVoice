import SwiftUI
import SwiftData
import FlowVoiceCore

struct NotesView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \QuickNote.createdAt, order: .reverse) private var notes: [QuickNote]

    @State private var isRecording = false
    @State private var status = "One tap captures a cleaned, auto-titled voice note."

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    FlowCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(status)
                                .font(.subheadline)
                                .foregroundStyle(FlowTheme.secondary)
                            Button {
                                Task { await toggle() }
                            } label: {
                                Label(isRecording ? "Stop and save" : "Record quick note", systemImage: isRecording ? "stop.fill" : "mic.fill")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                            .tint(isRecording ? .red : Color.indigo)
                        }
                    }

                    if notes.isEmpty {
                        VStack(spacing: 8) {
                            Text("No scratch notes yet")
                                .font(.title2.weight(.semibold))
                            Text("Quick voice notes will appear here.")
                                .foregroundStyle(FlowTheme.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 28)
                    } else {
                        ForEach(notes) { note in
                            NavigationLink {
                                NoteDetailView(note: note)
                            } label: {
                                FlowCard {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text(note.title).font(.headline).foregroundStyle(FlowTheme.ink)
                                        Text(note.cleanedText)
                                            .font(.subheadline)
                                            .foregroundStyle(FlowTheme.secondary)
                                            .lineLimit(3)
                                        Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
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
                .padding(.bottom, 24)
            }
            .background(FlowScreenBackground())
            .navigationTitle("Scratchpad")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    FlowToolbarMenuButton { model.showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.settings.recordThroughApp {
                        MicrophoneSwitch(audio: model.audioSession, recorder: model.recorder)
                    }
                }
            }
            .onAppear {
                if model.pendingQuickNote {
                    model.pendingQuickNote = false
                    Task { await start() }
                }
            }
            .onChange(of: model.pendingQuickNote) { _, pending in
                if pending {
                    model.pendingQuickNote = false
                    Task { await start() }
                }
            }
        }
    }

    private func toggle() async {
        if isRecording {
            await stop()
        } else {
            await start()
        }
    }

    private func start() async {
        guard !isRecording else { return }
        let granted = await PermissionService.requestAll()
        guard granted else {
            model.lastError = "Microphone permission is required for voice notes."
            return
        }
        do {
            try model.audioSession.activate(quietMode: model.settings.quietModeDefault)
            _ = try model.recorder.start(quietMode: model.settings.quietModeDefault)
            isRecording = true
            status = "Listening…"
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func stop() async {
        guard let result = model.recorder.stop() else { return }
        isRecording = false
        status = "Transcribing and cleaning…"
        do {
            let processed = try await model.transcribeAndClean(
                fileURL: result.url,
                duration: result.duration,
                language: model.settings.languageCode,
                tone: model.settings.defaultTone,
                context: .notes
            )
            let title = autoTitle(processed.cleaned)
            let note = QuickNote(
                title: title,
                rawText: processed.raw,
                cleanedText: processed.cleaned,
                durationSeconds: result.duration
            )
            modelContext.insert(note)
            try modelContext.save()
            try? FileManager.default.removeItem(at: result.url)
            status = "Saved “\(title)”."
        } catch {
            model.lastError = error.localizedDescription
            status = "Could not save the note."
        }
    }

    private func autoTitle(_ text: String) -> String {
        let words = text.split(separator: " ")
        let clipped = words.prefix(8).joined(separator: " ")
        return clipped.isEmpty ? "Voice Note" : clipped
    }
}

struct NoteDetailView: View {
    @Bindable var note: QuickNote
    @StateObject private var hold = SyncHold()

    var body: some View {
        Form {
            TextField("Title", text: $note.title)
            Section("Note") {
                TextEditor(text: $note.cleanedText)
                    .frame(minHeight: 220)
            }
            Section("Original transcript") {
                Text(note.rawText)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Note")
        .navigationBarTitleDisplayMode(.inline)
    }
}
