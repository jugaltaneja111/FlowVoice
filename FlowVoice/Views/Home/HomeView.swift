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
    @State private var status = "Ready"
    @State private var query = ""
    @State private var processing = false
    @State private var expanded: UUID?
    @State private var original = false
    @State private var deleting: DictationRecord?
    @State private var copied: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(KeyboardHistoryInbox.disabledKey, store: AppGroupConstants.sharedDefaults) private var historyDisabled = false
    @State private var speaker = AVSpeechSynthesizer()

    private var padVisible: Bool {
        showPad || isDictating
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if query.isEmpty || isDictating || processing {
                        statsHero
                        if padVisible { livePad }
                        if !model.keyboardSeen { setupCard }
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
                    Button { showPad.toggle() } label: {
                        Image(systemName: showPad ? "rectangle.compress.vertical" : "square.and.pencil")
                    }.accessibilityLabel(showPad ? "Hide pad" : "Show pad")
                }
            }
            .searchable(text: $query, prompt: "Search dictations")
            .onAppear { model.importKeyboardHistory() }
            .confirmationDialog("Delete this dictation?", isPresented: Binding(
                get: { deleting != nil }, set: { if !$0 { deleting = nil } }
            ), presenting: deleting) { item in
                Button("Delete", role: .destructive) {
                    modelContext.delete(item)
                    model.saveChanges(modelContext)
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
                .tint(.indigo)
            }
        }
    }

    private var statsHero: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let duration = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0
        return VStack(spacing: 18) {
            VStack(spacing: 14) {
                if isDictating {
                    LiveMeter(recorder: model.recorder)
                } else {
                    Label(processing ? "Processing…" : model.router.activeSpeechEngineLabel(),
                          systemImage: processing ? "ellipsis" : "waveform")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(FlowTheme.lavender)
                        .frame(minHeight: 32)
                }
                Button {
                    guard !processing else { return }
                    processing = true
                    Task {
                        await toggleDictation()
                        processing = false
                    }
                } label: {
                    Image(systemName: isDictating ? "stop.fill" : "mic.fill")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(width: 80, height: 80)
                        .background(isDictating ? Color.red : Color.indigo, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.2)))
                        .padding(7)
                        .background(isDictating ? Color.red.opacity(0.14) : FlowTheme.lavenderTint, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(processing)
                .accessibilityLabel(isDictating ? "Stop recording" : "Start dictation")
                Text(isDictating ? "Tap to finish" : (processing ? "Please wait…" : "Tap to dictate"))
                    .font(.headline)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
            .background(LinearGradient(colors: [FlowTheme.lavenderTint, FlowTheme.card],
                startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 26))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isDictating)
            HStack {
                stat("\(history.count)", "Dictations")
                Spacer()
                stat("\(words)", "Words")
                Spacer()
                stat(String(format: "%.0f", wpm), "Avg WPM")
            }.padding(.horizontal, 10)
            if historyDisabled {
                Label("New dictations aren’t saved", systemImage: "eye.slash").font(.footnote)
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

    @ViewBuilder private var historySection: some View {
        let groups = groupedHistory
        if groups.isEmpty {
            if query.isEmpty {
                ContentUnavailableView("No dictations yet", systemImage: "waveform",
                    description: Text(historyDisabled ? "History is off in Settings." : "Dictate here or use the FlowVoice keyboard."))
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            ForEach(groups, id: \.day) { group in
                Text(group.title).font(.headline).foregroundStyle(FlowTheme.secondary).padding(.top, 8)
                ForEach(group.records) { record in historyCard(record) }
            }
        }
    }

    private func historyCard(_ record: DictationRecord) -> some View {
        let open = expanded == record.id
        let content = open && original ? record.rawText : record.cleanedText
        return FlowCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(record.createdAt.formatted(date: .omitted, time: .shortened))
                    Text("·")
                    Text("\(record.wordCount) words")
                    Spacer()
                    Button {
                        UIPasteboard.general.string = content
                        copied = record.id
                        Task {
                            try? await Task.sleep(nanoseconds: 1_300_000_000)
                            if copied == record.id { copied = nil }
                        }
                    } label: {
                        Image(systemName: copied == record.id ? "checkmark" : "doc.on.doc")
                            .frame(width: 36, height: 32)
                    }.accessibilityLabel("Copy")
                    Menu {
                        Button("Read aloud", systemImage: "speaker.wave.2") { speak(content) }
                        Button("Clean up again", systemImage: "wand.and.stars") {
                            Task { await retry(record) }
                        }
                        ShareLink(item: content)
                        Button("Delete", systemImage: "trash", role: .destructive) { deleting = record }
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 32, height: 32) }
                    .accessibilityLabel("More actions")
                }.font(.subheadline).foregroundStyle(FlowTheme.secondary)
                if open {
                    Picker("Version", selection: $original) {
                        Text("Cleaned").tag(false)
                        Text("Original").tag(true)
                    }.pickerStyle(.segmented)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) {
                        original = false
                        expanded = open ? nil : record.id
                    }
                } label: {
                    HStack(alignment: .top) {
                        Text(content).multilineTextAlignment(.leading).lineLimit(open ? nil : 3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: open ? "chevron.up" : "chevron.down")
                            .font(.caption).foregroundStyle(FlowTheme.secondary)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if open {
                    Text("\(record.languageCode)  ·  \(record.durationSeconds, specifier: "%.1f") s  ·  \(record.wordsPerMinute, specifier: "%.0f") WPM")
                        .font(.caption).foregroundStyle(FlowTheme.secondary)
                }
            }
        }
    }

    private var groupedHistory: [(day: Date, title: String, records: [DictationRecord])] {
        let calendar = Calendar.current
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = history.filter {
            term.isEmpty || $0.rawText.localizedStandardContains(term) || $0.cleanedText.localizedStandardContains(term)
        }
        let grouped = Dictionary(grouping: matches) { calendar.startOfDay(for: $0.createdAt) }
        return grouped.keys.sorted(by: >).map { day in
            let title = calendar.isDateInToday(day) ? "Today" :
                (calendar.isDateInYesterday(day) ? "Yesterday" : day.formatted(date: .abbreviated, time: .omitted))
            return (day, title, grouped[day] ?? [])
        }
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
            _ = try model.recorder.start(quietMode: model.settings.quietModeDefault, sessionPrepared: true)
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

private struct LiveMeter: View {
    @ObservedObject var recorder: AudioFileRecorder
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        HStack(spacing: 12) {
            Text(String(format: "%02d:%02d", Int(recorder.elapsed) / 60, Int(recorder.elapsed) % 60))
                .font(.headline.monospacedDigit())
            HStack(spacing: 3) {
                ForEach(0..<17, id: \.self) { index in
                    let weight = 1 - abs(CGFloat(index - 8)) / 12
                    Capsule().fill(Color.red)
                        .frame(width: 3, height: 4 + weight * (reduced ? 10 : CGFloat(recorder.level) * 26))
                }
            }.frame(height: 32)
                .animation(reduced ? nil : .linear(duration: 0.09), value: recorder.level)
                .accessibilityHidden(true)
        }
    }
}
