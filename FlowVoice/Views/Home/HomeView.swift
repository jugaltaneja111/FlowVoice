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
    @State private var lastEngine: AIEngineKind?
    @State private var speaker = AVSpeechSynthesizer()

    var body: some View {
        VStack(spacing: 0) {
            FlowTopBar(title: "Dictation", onMenu: { model.showSettings = true }, trailing: AnyView(enginePill))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !model.keyboardSeen {
                        setupCard
                    }
                    statsHero
                    if showPad {
                        livePad
                    }
                    historySection
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
        }
    }

    private var enginePill: some View {
        Text(model.router.activeCleanupEngineLabel())
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(FlowTheme.lavenderTint, in: Capsule())
            .foregroundStyle(FlowTheme.lavender)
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
                .tint(FlowTheme.lavender)
            }
        }
    }

    private var statsHero: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let duration = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0
        return FlowCard(padding: 20) {
            VStack(spacing: 16) {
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
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(isDictating ? .red : FlowTheme.ink)

                    Button(showPad ? "Hide pad" : "Live test pad") {
                        showPad.toggle()
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func stat(_ value: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.system(size: 28, weight: .semibold, design: .serif))
            Text(title)
                .font(.caption)
                .foregroundStyle(FlowTheme.secondary)
        }
    }

    private var livePad: some View {
        FlowCard {
            VStack(alignment: .leading, spacing: 10) {
                Text("Live test pad")
                    .font(.headline)
                TextEditor(text: $padText)
                    .frame(minHeight: 140)
                    .scrollContentBackground(.hidden)
                Text(status)
                    .font(.footnote)
                    .foregroundStyle(FlowTheme.secondary)
                Button("Clear") { padText = "" }
                    .font(.subheadline.weight(.semibold))
            }
        }
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 14) {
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
                    ForEach(group.records) { record in
                        historyCard(record)
                    }
                }
            }
        }
    }

    private func historyCard(_ record: DictationRecord) -> some View {
        FlowCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(record.cleanedText)
                    .font(.body)
                Text(record.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(FlowTheme.secondary)
                HStack(spacing: 16) {
                    action("Play", "play.fill") { speak(record.cleanedText) }
                    action("Retry", "arrow.clockwise") {
                        Task { await retry(record) }
                    }
                    action("Copy", "doc.on.doc") {
                        UIPasteboard.general.string = record.cleanedText
                    }
                }
            }
        }
    }

    private func action(_ title: String, _ icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .frame(width: 44, height: 44)
                    .background(FlowTheme.lavenderTint, in: Circle())
                    .foregroundStyle(FlowTheme.lavender)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(FlowTheme.secondary)
            }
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
        try? modelContext.save()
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
            lastEngine = processed.engine
            model.persistDictation(
                raw: processed.raw,
                cleaned: processed.cleaned,
                duration: result.duration,
                engine: processed.engine
            )
            status = "Inserted cleaned dictation."
        } catch {
            model.lastError = error.localizedDescription
            status = "Dictation failed."
        }
    }
}
