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
            List {
                Section {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(status)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        HStack {
                            WaveformMeter(level: model.recorder.level, active: isRecording)
                            Spacer()
                            Text(isRecording ? MeetingDTO.formatTimestamp(model.recorder.elapsed) : "Ready")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            Task { await toggle() }
                        } label: {
                            Label(isRecording ? "Stop and save" : "Record quick note", systemImage: isRecording ? "stop.fill" : "mic.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(isRecording ? .red : .accentColor)
                    }
                    .padding(.vertical, 8)
                }

                Section("Saved notes") {
                    if notes.isEmpty {
                        Text("No voice notes yet.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(notes) { note in
                        NavigationLink {
                            NoteDetailView(note: note)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(note.title).font(.headline)
                                Text(note.cleanedText)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                                Text(note.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .onDelete(perform: delete)
                }
            }
            .navigationTitle("Notes")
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
            try? modelContext.save()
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

    private func delete(at offsets: IndexSet) {
        for index in offsets {
            modelContext.delete(notes[index])
        }
        try? modelContext.save()
    }
}

struct NoteDetailView: View {
    @Bindable var note: QuickNote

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
