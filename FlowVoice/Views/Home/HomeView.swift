import SwiftUI
import SwiftData
import AVFoundation
import FlowVoiceCore

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictationRecord.createdAt, order: .reverse) private var history: [DictationRecord]

    @State private var padText = ""
    @State private var isDictating = false
    @State private var showPad = false
    @State private var status = "Tap Dictate and speak. FlowVoice cleans fillers, corrections, and tone."
    @State private var speaker = AVSpeechSynthesizer()

    private var padVisible: Bool {
        showPad || isDictating || !padText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !model.keyboardSeen {
                        setupCard
                    }
                    statsHero
                    if padVisible {
                        livePad
                    }
                    historySection
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(FlowScreenBackground())
            .navigationTitle("Dictation")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    FlowToolbarMenuButton { model.showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text(model.router.activeSpeechEngineLabel())
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .foregroundStyle(FlowTheme.lavender)
                }
            }
        }
    }

    private var setupCard: some View {
        FlowCard {
            VStack(alignment: .leading, spacing: 8) {
                Label("Finish keyboard setup", systemImage: "keyboard")
                    .font(.headline)
                Text("Enable the FlowVoice keyboard in Settings, then switch to it with the globe key.")
                    .font(.subheadline)
                    .foregroundStyle(FlowTheme.secondary)
                Button("Open keyboard walkthrough") {
                    model.showSettings = true
                }
                .buttonStyle(.borderedProminent)
                .tint(FlowTheme.ink)
            }
        }
    }

    private var statsHero: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let duration = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0
        return FlowCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    stat("\(history.count)", "Dictations")
                    Spacer()
                    stat("\(words)", "Words")
                    Spacer()
                    stat(String(format: "%.0f", wpm), "Avg WPM")
                }
                HStack(spacing: 10) {
                    Button {
                        Task { await toggleDictation() }
                    } label: {
                        Label(isDictating ? "Stop" : "Dictate", systemImage: isDictating ? "stop.fill" : "mic.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(isDictating ? .red : FlowTheme.ink)

                    Button(padVisible ? "Hide pad" : "Test pad") {
                        showPad.toggle()
                        if !showPad, !isDictating, padText.isEmpty {
                            status = "Tap Dictate and speak. FlowVoice cleans fillers, corrections, and tone."
                        }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
            }
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.title2.weight(.semibold))
            Text(title)
                .font(.caption)
                .foregroundStyle(FlowTheme.secondary)
        }
    }

    private var livePad: some View {
        FlowCard {
            VStack(alignment: .leading, spacing: 8) {
                TextEditor(text: $padText)
                    .frame(minHeight: 72, maxHeight: 120)
                    .scrollContentBackground(.hidden)
                HStack {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(FlowTheme.secondary)
                    Spacer()
                    Button("Clear") {
                        padText = ""
                        showPad = false
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if history.isEmpty {
                FlowCard {
                    Text("Your cleaned dictations will land here.")
                        .foregroundStyle(FlowTheme.secondary)
                }
            } else {
                ForEach(groupedHistory, id: \.title) { group in
                    Text(group.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(FlowTheme.secondary)
                        .padding(.top, 4)
                    ForEach(group.records) { record in
                        historyCard(record)
                    }
                }
            }
        }
    }

    private func historyCard(_ record: DictationRecord) -> some View {
        FlowCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(record.cleanedText)
                    .font(.body)
                    .foregroundStyle(FlowTheme.ink)
                Text(record.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(FlowTheme.secondary)
                HStack(spacing: 8) {
                    compactAction("Play", "play.fill") { speak(record.cleanedText) }
                    compactAction("Retry", "arrow.clockwise") {
                        Task { await retry(record) }
                    }
                    compactAction("Copy", "doc.on.doc") {
                        UIPasteboard.general.string = record.cleanedText
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button {
                UIPasteboard.general.string = record.cleanedText
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .tint(FlowTheme.lavender)
        }
    }

    private func compactAction(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(FlowTheme.lavenderTint, in: Capsule())
                .foregroundStyle(FlowTheme.lavender)
        }
        .buttonStyle(.plain)
    }

    private var groupedHistory: [(title: String, records: [DictationRecord])] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: Array(history.prefix(40))) { record -> String in
            if calendar.isDateInToday(record.createdAt) { return "Today" }
            return record.createdAt.formatted(.dateTime.month(.abbreviated).day())
        }
        return grouped.keys.sorted { lhs, rhs in
            if lhs == "Today" { return true }
            if rhs == "Today" { return false }
            return lhs > rhs
        }.map { ($0, grouped[$0] ?? []) }
    }

    private func speak(_ text: String) {
        speaker.stopSpeaking(at: .immediate)
        speaker.speak(AVSpeechUtterance(string: text))
    }

    private func retry(_ record: DictationRecord) async {
        let cleaned = LocalCleanupEngine().cleanup(
            CleanupRequest(
                rawText: record.rawText,
                tone: model.settings.defaultTone,
                context: model.settings.defaultContext,
                dictionary: model.dictionaryEntries(),
                snippets: model.snippets(),
                languageCode: record.languageCode
            )
        )
        record.cleanedText = cleaned.text
        record.wordCount = cleaned.text.split { $0.isWhitespace }.count
        model.saveChanges(modelContext)
    }

    private func toggleDictation() async {
        if isDictating {
            await finishDictation()
        } else {
            await startDictation()
        }
    }

    private func startDictation() async {
        let granted = await PermissionService.requestAll()
        guard granted else {
            model.lastError = "Microphone and speech permissions are required."
            return
        }
        do {
            try model.audioSession.activate(quietMode: model.settings.quietModeDefault)
            _ = try model.recorder.start(quietMode: model.settings.quietModeDefault)
            isDictating = true
            showPad = true
            status = "Listening…"
        } catch {
            model.lastError = error.localizedDescription
        }
    }

    private func finishDictation() async {
        guard let result = model.recorder.stop() else { return }
        isDictating = false
        status = "Cleaning up…"
        do {
            let processed = try await model.transcribeAndClean(
                fileURL: result.url,
                duration: result.duration,
                language: model.settings.languageCode,
                tone: model.settings.defaultTone,
                context: model.settings.defaultContext
            )
            if padText.isEmpty {
                padText = processed.cleaned
            } else {
                padText += (padText.hasSuffix(" ") ? "" : " ") + processed.cleaned
            }
            guard model.persistDictation(
                raw: processed.raw,
                cleaned: processed.cleaned,
                duration: result.duration,
                engine: processed.engine
            ) else { status = "Unsaved"; return }
            try? FileManager.default.removeItem(at: result.url)
            if let note = model.router.lastSpeechFallbackNote() {
                status = note
            } else {
                status = "Inserted cleaned dictation."
            }
        } catch {
            model.lastError = error.localizedDescription
            status = "Dictation failed."
        }
    }
}
