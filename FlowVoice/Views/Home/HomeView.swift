import SwiftUI
import SwiftData
import FlowVoiceCore

struct HomeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictationRecord.createdAt, order: .reverse) private var history: [DictationRecord]

    @State private var padText = ""
    @State private var isDictating = false
    @State private var status = "Tap Dictate and speak. FlowVoice cleans fillers, corrections, and tone."
    @State private var lastEngine: AIEngineKind?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    keyboardBanner
                    statsRow
                    dictationPad
                    historySection
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("FlowVoice")
        }
    }

    private var keyboardBanner: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(
                model.keyboardSeen ? "Keyboard connected" : "Finish keyboard setup",
                systemImage: model.keyboardSeen ? "checkmark.seal.fill" : "keyboard"
            )
            .font(.headline)
            Text(model.keyboardSeen
                 ? "The FlowVoice keyboard has reached the shared App Group."
                 : "Enable the FlowVoice keyboard in Settings, then switch to it with the globe key.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if !model.keyboardSeen {
                Button("Open keyboard walkthrough") {
                    model.selectedTab = .settings
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var statsRow: some View {
        let words = history.reduce(0) { $0 + $1.wordCount }
        let duration = history.reduce(0.0) { $0 + $1.durationSeconds }
        let wpm = duration > 0 ? Double(words) / (duration / 60) : 0
        return HStack(spacing: 12) {
            StatCard(title: "Dictations", value: "\(history.count)")
            StatCard(title: "Words", value: "\(words)")
            StatCard(title: "Avg WPM", value: String(format: "%.0f", wpm))
        }
    }

    private var dictationPad: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Live test pad")
                    .font(.headline)
                Spacer()
                if let lastEngine {
                    Text(lastEngine == .cloud ? "Cloud" : "On-device")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.thinMaterial, in: Capsule())
                }
            }
            TextEditor(text: $padText)
                .frame(minHeight: 160)
                .padding(8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
            Text(status)
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack {
                Button {
                    Task { await toggleDictation() }
                } label: {
                    Label(isDictating ? "Stop" : "Dictate", systemImage: isDictating ? "stop.fill" : "mic.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(isDictating ? .red : .accentColor)

                Button("Clear") { padText = "" }
                    .buttonStyle(.bordered)
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent dictation")
                .font(.headline)
            if history.isEmpty {
                Text("Your cleaned dictations will land here.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(history.prefix(12)) { record in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.cleanedText)
                            .font(.body)
                        Text("\(record.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(record.wordCount) words · \(Int(record.wordsPerMinute)) wpm")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                    Divider()
                }
            }
        }
        .padding()
        .background(.background, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

struct StatCard: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.title2.weight(.semibold))
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
