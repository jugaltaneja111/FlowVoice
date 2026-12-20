import Foundation
import SwiftData
import SwiftUI
import FlowVoiceCore

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: FlowVoiceSettings
    @Published var selectedTab: AppTab = .home
    @Published var pendingQuickNote = false
    @Published var pendingDictationSession = false
    @Published var lastError: String?
    @Published var keyboardSeen = false

    let secrets: SecretStore
    let network: NetworkMonitor
    let router: HybridAIRouter
    let settingsStore: SettingsStore
    let ipcStore: AppGroupStore
    let audioSession: BackgroundAudioSessionController
    let recorder = AudioFileRecorder()

    private var commandObserver: DarwinNotificationObserver?
    private var heartbeatObserver: DarwinNotificationObserver?
    private var modelContext: ModelContext?
    private var lastProcessedCommandID: UUID?

    init() {
        let defaults = AppGroupConstants.sharedDefaults
        let settingsStore = SettingsStore(defaults: defaults)
        let settings = settingsStore.load()
        let secrets = SecretStoreFactory.makeDefault()
        let network = NetworkMonitor()
        self.settings = settings
        self.settingsStore = settingsStore
        self.secrets = secrets
        self.network = network
        self.ipcStore = AppGroupStore(defaults: defaults)
        self.audioSession = BackgroundAudioSessionController()
        self.router = HybridAIRouter(
            settings: settings,
            secrets: secrets,
            network: network,
            onDeviceSpeech: AppleSpeechEngine()
        )
        self.keyboardSeen = ipcStore.keyboardHasBeenSeen()
        startIPCObservers()
    }

    func attach(context: ModelContext) {
        modelContext = context
        seedIfNeeded(context: context)
    }

    func saveSettings() {
        settingsStore.save(settings)
        router.updateSettings(settings)
    }

    func dictionaryEntries() -> [DictionaryEntryDTO] {
        guard let modelContext else { return [] }
        let descriptor = FetchDescriptor<DictionaryEntry>(sortBy: [SortDescriptor(\.term)])
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.dto)
    }

    func snippets() -> [VoiceSnippetDTO] {
        guard let modelContext else { return [] }
        let descriptor = FetchDescriptor<VoiceSnippet>(sortBy: [SortDescriptor(\.triggerPhrase)])
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.dto)
    }

    func meetings() -> [MeetingDTO] {
        guard let modelContext else { return [] }
        let descriptor = FetchDescriptor<Meeting>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        return ((try? modelContext.fetch(descriptor)) ?? []).map(\.dto)
    }

    func persistDictation(
        raw: String,
        cleaned: String,
        duration: TimeInterval,
        engine: AIEngineKind
    ) {
        guard let modelContext else { return }
        let record = DictationRecord(
            rawText: raw,
            cleanedText: cleaned,
            languageCode: settings.languageCode,
            tone: settings.defaultTone,
            engine: engine,
            durationSeconds: duration,
            wordCount: cleaned.split { $0.isWhitespace }.count
        )
        modelContext.insert(record)
        try? modelContext.save()
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme == AppGroupConstants.urlScheme else { return }
        if url.host == "dictate" || url.path.contains("dictate") {
            pendingDictationSession = true
            Task { await beginDictationSessionFromKeyboard() }
        } else if url.host == "note" {
            pendingQuickNote = true
            selectedTab = .notes
        }
    }

    func beginDictationSessionFromKeyboard() async {
        selectedTab = .home
        let granted = await PermissionService.requestAll()
        guard granted else {
            publishFailure("Microphone or speech permission is required.")
            return
        }
        do {
            try audioSession.activate(quietMode: settings.quietModeDefault)
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .ready
            snapshot.audioSessionActive = true
            snapshot.lastHeartbeat = Date()
            snapshot.errorMessage = nil
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.state)
            await processKeyboardCommandIfNeeded()
        } catch {
            publishFailure(error.localizedDescription)
        }
    }

    func processKeyboardCommandIfNeeded() async {
        guard let command = ipcStore.loadCommand() else { return }
        if command.id == lastProcessedCommandID { return }
        lastProcessedCommandID = command.id
        switch command.kind {
        case .start:
            await startKeyboardDictation(command)
        case .stop:
            await finishKeyboardDictation()
        case .cancel:
            recorder.cancel()
            publishPhase(.cancelled)
        case .undo, .ping:
            break
        }
    }

    private func startKeyboardDictation(_ command: DictationCommand) async {
        do {
            try audioSession.activate(quietMode: command.quietMode)
            _ = try recorder.start(quietMode: command.quietMode)
            var snapshot = ipcStore.loadSnapshot()
            snapshot.sessionID = command.id
            snapshot.phase = .recording
            snapshot.partialText = "Listening…"
            snapshot.languageCode = command.languageCode
            snapshot.tone = command.tone
            snapshot.quietMode = command.quietMode
            snapshot.errorMessage = nil
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.state)
        } catch {
            publishFailure(error.localizedDescription)
        }
    }

    private func finishKeyboardDictation() async {
        guard let result = recorder.stop() else {
            publishFailure("No audio was captured.")
            return
        }
        publishPhase(.processing, partial: "Polishing…")
        do {
            let processed = try await transcribeAndClean(
                fileURL: result.url,
                duration: result.duration,
                language: ipcStore.loadSnapshot().languageCode,
                tone: ipcStore.loadSnapshot().tone,
                context: ipcStore.loadCommand()?.context ?? settings.defaultContext
            )
            persistDictation(
                raw: processed.raw,
                cleaned: processed.cleaned,
                duration: result.duration,
                engine: processed.engine
            )
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .completed
            snapshot.finalText = processed.cleaned
            snapshot.partialText = processed.cleaned
            snapshot.engine = processed.engine
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.result)
            DarwinNotifier.post(DarwinNotificationName.state)
        } catch {
            publishFailure(error.localizedDescription)
        }
    }

    func transcribeAndClean(
        fileURL: URL,
        duration: TimeInterval,
        language: String,
        tone: ToneStyle,
        context: ContextPreset
    ) async throws -> (raw: String, cleaned: String, engine: AIEngineKind, segments: [TranscriptionSegmentResult]) {
        let hints = router.dictionaryHints(from: dictionaryEntries())
        let transcription = try await router.transcribe(
            TranscriptionRequest(
                audio: AudioPayload(fileURL: fileURL, mimeType: "audio/m4a", durationSeconds: duration),
                languageCode: language,
                dictionaryHints: hints,
                quietMode: settings.quietModeDefault
            )
        )
        let cleanup = try await router.cleanup(
            CleanupRequest(
                rawText: transcription.text,
                tone: tone,
                context: context,
                dictionary: dictionaryEntries(),
                snippets: snippets(),
                languageCode: language
            )
        )
        return (transcription.text, cleanup.text, cleanup.engine, transcription.segments)
    }

    private func startIPCObservers() {
        commandObserver = DarwinNotificationObserver(name: DarwinNotificationName.command) { [weak self] in
            Task { @MainActor in
                await self?.processKeyboardCommandIfNeeded()
            }
        }
        heartbeatObserver = DarwinNotificationObserver(name: DarwinNotificationName.heartbeat) { [weak self] in
            Task { @MainActor in
                self?.keyboardSeen = self?.ipcStore.keyboardHasBeenSeen() ?? false
            }
        }
    }

    private func publishPhase(_ phase: DictationPhase, partial: String = "") {
        var snapshot = ipcStore.loadSnapshot()
        snapshot.phase = phase
        if !partial.isEmpty {
            snapshot.partialText = partial
        }
        snapshot.updatedAt = Date()
        ipcStore.saveSnapshot(snapshot)
        DarwinNotifier.post(DarwinNotificationName.state)
    }

    private func publishFailure(_ message: String) {
        lastError = message
        var snapshot = ipcStore.loadSnapshot()
        snapshot.phase = .failed
        snapshot.errorMessage = message
        snapshot.updatedAt = Date()
        ipcStore.saveSnapshot(snapshot)
        DarwinNotifier.post(DarwinNotificationName.state)
    }

    private func seedIfNeeded(context: ModelContext) {
        let dictionaryCount = (try? context.fetchCount(FetchDescriptor<DictionaryEntry>())) ?? 0
        if dictionaryCount == 0 {
            context.insert(DictionaryEntry(term: "FlowVoice", spokenForms: ["flow voice"]))
        }
        let snippetCount = (try? context.fetchCount(FetchDescriptor<VoiceSnippet>())) ?? 0
        if snippetCount == 0 {
            context.insert(VoiceSnippet(triggerPhrase: "my email", templateText: "hello@example.com"))
        }
        try? context.save()
    }
}

enum AppTab: Hashable {
    case home
    case meetings
    case notes
    case personalize
    case settings
}

enum IntentLaunchFlag {
    static let quickNote = "intent.quickNote"
    static let dictation = "intent.dictation"
}
