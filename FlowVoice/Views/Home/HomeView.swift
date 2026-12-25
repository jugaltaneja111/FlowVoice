import SwiftUI
import SwiftData
import AVFoundation
import FlowVoiceCore

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictationRecord.createdAt, order: .reverse) private var history: [DictationRecord]

    @Environment(\.horizontalSizeClass) private var width
    @State private var padText = ""
    @State private var isDictating = false
    @State private var showPad = false
    @State private var status = "Ready"
    @State private var editing: DictationRecord?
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
                // On a wide iPad the tabs share this bar, and iOS would hide the microphone switch.
                if width == .regular {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Button("Dictation insights", systemImage: "chart.bar") { showInsights = true }
                            Button(showPad ? "Hide pad" : "Show pad", systemImage: showPad ? "rectangle.compress.vertical" : "square.and.pencil") { showPad.toggle() }
                        } label: { Image(systemName: "ellipsis") }
                            .accessibilityLabel("More")
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showInsights = true } label: {
                            Image(systemName: "chart.bar")
                        }.accessibilityLabel("Dictation insights")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showPad.toggle() } label: {
                            Image(systemName: showPad ? "rectangle.compress.vertical" : "square.and.pencil")
                        }.accessibilityLabel(showPad ? "Hide pad" : "Show pad")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.settings.recordThroughApp {
                        MicrophoneSwitch(audio: model.audioSession, recorder: model.recorder)
                    }
                }
            }
            .sheet(isPresented: $showInsights) {
                ActivitySheet(history: history)
            }
            .sheet(item: $editing) { record in
                RewriteSheet(record: record).environmentObject(model)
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

    @State private var showInsights = false

    private var statsHero: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let pace = SpeakingPace(history.map { ($0.wordCount, $0.durationSeconds) }).wordsPerMinute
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
            Menu {
                Picker("Writing mode", selection: $model.settings.writingMode) {
                    ForEach(model.settings.orderedModes) { mode in
                        Text((model.settings.favourites.contains(mode) ? "★ " : "") + mode.rawValue).tag(mode)
                    }
                }
            } label: {
                HStack {
                    Image(systemName: "textformat")
                    Text(model.settings.writingMode.rawValue)
                    Image(systemName: "chevron.up.chevron.down").font(.caption)
                }.font(.subheadline.weight(.medium))
            }
            .disabled(isDictating || processing)
            .onChange(of: model.settings.writingMode) { _, _ in model.saveSettings() }
            HStack {
                stat("\(history.count)", "Dictations")
                Spacer()
                stat("\(words)", "Words")
                Spacer()
                stat(pace.map(String.init) ?? "–", "Avg WPM")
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
                    Text("\(record.wordCount) \(record.wordCount == 1 ? "word" : "words")")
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
                        Button("Edit & rewrite", systemImage: "pencil") { editing = record }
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
                    Group {
                        if record.durationSeconds > 0 {
                            Text("\(record.languageCode)  ·  \(record.durationSeconds, specifier: "%.1f") s  ·  \(record.wordsPerMinute, specifier: "%.0f") WPM")
                        } else { Text(record.languageCode) }
                    }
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
            if WritingPlan.isFormatting(processed.cleaned) {
                padText += processed.cleaned
            } else if padText.isEmpty {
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

private struct RewriteSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var entries: [DictionaryEntry]
    let record: DictationRecord
    @StateObject private var hold = SyncHold()
    @State private var mode: WritingMode = .professional
    @State private var draft = ""
    @State private var baseline = ""
    @State private var running = false
    @State private var learn = false
    @State private var errorText = ""

    private var suggestion: CorrectionPair? {
        CorrectionPair(before: baseline, after: draft)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Original speech") { Text(record.rawText).textSelection(.enabled) }
                Section {
                    Picker("Style", selection: $mode) {
                        ForEach(WritingMode.allCases) { option in Text(option.rawValue).tag(option) }
                    }
                    Button {
                        Task { await rewrite() }
                    } label: {
                        if running { ProgressView() } else { Label("Preview rewrite", systemImage: "wand.and.stars") }
                    }
                } footer: {
                    Text("Uses the original transcript and your text cleanup settings. " + model.router.activeCleanupEngineLabel())
                }
                Section("Editable result") {
                    TextEditor(text: $draft).frame(minHeight: 125)
                        .onChange(of: draft) { _, _ in learn = false }
                    Button("Copy result") { UIPasteboard.general.string = draft }
                }
                if let pair = suggestion {
                    Section {
                        Toggle("Remember “\(pair.spoken)” as “\(pair.preferred)”", isOn: $learn)
                    } header: { Text("Suggested correction") } footer: {
                        Text("Adds this spoken form to My Voice when you save. Review it before enabling.")
                    }
                }
                if !errorText.isEmpty { Text(errorText).foregroundStyle(.red) }
            }
            .disabled(running)
            .navigationTitle("Edit & rewrite")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(running || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                draft = record.cleanedText
                baseline = draft
                mode = model.settings.writingMode
            }
        }
    }

    private func rewrite() async {
        running = true
        defer { running = false }
        errorText = ""
        let plan = WritingPlan(record.rawText, mode: mode, commands: false, englishLetters: model.settings.englishLetters,
                               tone: model.settings.defaultTone, context: model.settings.defaultContext)
        do {
            if mode == .verbatim {
                draft = plan.text
            } else {
                let request = plan.request(dictionary: model.dictionaryEntries(), snippets: model.snippets(),
                                           language: record.languageCode)
                let result = try await model.router.cleanup(request)
                draft = plan.finish(result.text, dictionary: request.dictionary)
            }
            baseline = draft
            learn = false
        } catch { errorText = error.localizedDescription }
    }

    private func save() {
        if learn, let pair = suggestion {
            let alias = pair.spoken
            if entries.contains(where: { entry in
                entry.term.caseInsensitiveCompare(pair.preferred) != .orderedSame &&
                (entry.term.caseInsensitiveCompare(alias) == .orderedSame ||
                 entry.spokenForms.contains { $0.caseInsensitiveCompare(alias) == .orderedSame })
            }) {
                errorText = "This phrase already belongs to another term. Review it in My Voice or turn off Remember."
                return
            }
            if let entry = entries.first(where: { $0.term.caseInsensitiveCompare(pair.preferred) == .orderedSame }) {
                if !entry.spokenForms.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame }) {
                    entry.spokenForms.append(alias)
                }
            } else {
                context.insert(DictionaryEntry(term: pair.preferred, spokenForms: [alias]))
            }
        }
        record.cleanedText = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        record.wordCount = record.cleanedText.split(whereSeparator: { $0.isWhitespace }).count
        do {
            try context.save()
            model.publishPersonalizationCache()
            dismiss()
        } catch { errorText = error.localizedDescription }
    }
}

private struct ActivitySheet: View {
    let history: [DictationRecord]
    @Environment(\.dismiss) private var dismiss
    @AppStorage("activity.dailyGoal") private var goal = 0
    @State private var period = 7
    @AppStorage("activity.typingSpeed") private var speed = 40
    private var pace: SpeakingPace {
        let calendar = Calendar.current
        let now = Date()
        let start = calendar.date(byAdding: .day, value: 1 - period, to: calendar.startOfDay(for: now)) ?? now
        return SpeakingPace(history.filter { $0.createdAt >= start && $0.createdAt <= now }
            .map { ($0.wordCount, $0.durationSeconds) })
    }

    var body: some View {
        let activity = DictationActivity(entries: history.map { ($0.createdAt, $0.wordCount) }, fortnight: period == 14, month: period == 30)
        let today = activity.daily.last ?? 0
        let days = activity.daily.count
        let summary = "FlowVoice · Last \(days) days · \(activity.total) words · \(activity.activeDays) active days"
        NavigationStack {
            List {
                Section {
                    Picker("Period", selection: $period) {
                        Text("7 days").tag(7)
                        Text("14 days").tag(14)
                        Text("30 days").tag(30)
                    }.pickerStyle(.segmented)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("\(activity.total) words").font(.title.bold())
                        HStack(alignment: .bottom, spacing: days == 30 ? 2 : 6) {
                            ForEach(activity.daily.indices, id: \.self) { index in
                                let value = activity.daily[index]
                                let fraction = CGFloat(value) / CGFloat(max(1, activity.daily.max() ?? 1))
                                let offset = index + 1 - days
                                let date = Calendar.current.date(byAdding: .day, value: offset, to: Date()) ?? Date()
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(value > 0 ? Color.indigo : Color.secondary.opacity(0.2))
                                        .frame(height: max(3, 96 * fraction))
                                    if days < 30 { Text(date, format: .dateTime.weekday(.narrow)).font(.caption2) }
                                }
                                .frame(maxWidth: .infinity)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("\(date.formatted(date: .abbreviated, time: .omitted)), \(value) words")
                            }
                        }
                    }.padding(.vertical, 8)
                    LabeledContent("The \(days) days before that", value: activity.previous == 0 ? "No dictations" : "\(activity.previous) words")
                    LabeledContent("Active days", value: "\(activity.activeDays) of \(days)")
                    ShareLink(item: summary) { Label("Share totals", systemImage: "square.and.arrow.up") }
                } footer: {
                    Text("Based on saved dictations. Only totals and the period are shared.")
                }
                Section {
                    LabeledContent("Estimated time saved", value: "\(pace.minutesSaved(typingSpeed: speed)) min")
                    Stepper("Typing speed · \(speed) WPM", value: $speed, in: 10...150, step: 5)
                } footer: {
                    Text("Estimated typing time minus recorded speech time for this period. Excludes editing, processing and dictations without a recorded length.")
                }
                Section("Personal goal") {
                    Stepper(goal == 0 ? "Daily goal off" : "\(goal) words a day", value: $goal, in: 0...10000, step: 100)
                    if goal > 0 {
                        ProgressView(value: Double(min(today, goal)), total: Double(goal)) {
                            Text("\(today) words today")
                        }.tint(.indigo)
                    }
                }
                Section("Shortcuts") {
                    Text("For quick dictation without opening FlowVoice, use Record Audio → Transcribe Audio with ElevenLabs → Copy to Clipboard. Keep recordings under a minute. Both voice shortcuts respect your history setting.")
                    Text("Add Format Text with FlowVoice in Shortcuts. Pass text from another app and send the result to a note, draft or clipboard.")
                }
            }
            .navigationTitle("Insights")
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
