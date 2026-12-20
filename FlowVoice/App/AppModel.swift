import Foundation
import SwiftData
import SwiftUI
import AVFoundation
import FlowVoiceCore

@MainActor
final class AppModel: ObservableObject {
    @Published var settings: FlowVoiceSettings
    @Published var selectedTab: AppTab = .dictation
    @Published var showSettings = false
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
    private var modelContainer: ModelContainer?
    private var modelContext: ModelContext?
    private var lastProcessedCommandID: UUID?
    private var meterTimer: Timer?

    init() {
        let defaults = AppGroupConstants.sharedDefaults
        let settingsStore = SettingsStore(defaults: defaults)
        let settings = settingsStore.load()
        let secrets = SharedSecretStore.makeDefault()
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
        ipcStore.publishAppGroupProbe("flowvoice-app-ready")
        startIPCObservers()
    }

    func attach(container: ModelContainer) {
        modelContainer = container
        attach(context: container.mainContext)
    }

    func attach(context: ModelContext) {
        modelContext = context
        seedIfNeeded(context: context)
    }

    func saveSettings() {
        settings.languageCode = LanguageCatalog.sanitizedLanguageCode(settings.languageCode)
        settingsStore.save(settings)
        router.updateSettings(settings)
    }

    func dictionaryEntries() -> [DictionaryEntryDTO] {
        fetchModels(FetchDescriptor<DictionaryEntry>(sortBy: [SortDescriptor(\.term)])).map { entry in
            DictionaryEntryDTO(
                id: entry.id,
                term: entry.term,
                spokenForms: Array(entry.spokenForms),
                notes: entry.notes,
                createdAt: entry.createdAt
            )
        }
    }

    func snippets() -> [VoiceSnippetDTO] {
        fetchModels(FetchDescriptor<VoiceSnippet>(sortBy: [SortDescriptor(\.triggerPhrase)])).map { snippet in
            VoiceSnippetDTO(
                id: snippet.id,
                triggerPhrase: snippet.triggerPhrase,
                templateText: snippet.templateText,
                createdAt: snippet.createdAt
            )
        }
    }

    func meetings() -> [MeetingDTO] {
        fetchModels(FetchDescriptor<Meeting>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)])).map { meeting in
            MeetingDTO(
                id: meeting.id,
                title: meeting.title,
                createdAt: meeting.createdAt,
                durationSeconds: meeting.durationSeconds,
                summary: meeting.summary,
                takeaways: Array(meeting.takeaways),
                segments: meeting.segments
                    .sorted { $0.startTime < $1.startTime }
                    .map(\.dto),
                actionItems: meeting.actionItems.map(\.dto),
                highlights: meeting.highlights.map(\.dto)
            )
        }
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
            selectedTab = .scratchpad
        } else if url.host == "settings" {
            showSettings = true
        }
    }

    func beginDictationSessionFromKeyboard() async {
        selectedTab = .dictation
        let granted = await PermissionService.requestAll()
        guard granted else {
            publishFailure("Microphone or speech permission is required.")
            return
        }
        do {
            try audioSession.activate(quietMode: settings.quietModeDefault)
            var snapshot = ipcStore.loadSnapshot()
            snapshot = DictationFlow.containerReady(
                snapshot: snapshot,
                routeName: audioSession.currentInputRouteName()
            )
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.state)
            if let fileName = ipcStore.loadPendingKeyboardAudio(),
               let container = AppGroupConstants.containerURL {
                await transcribePendingKeyboardAudio(container.appendingPathComponent(fileName))
                return
            }
            await processKeyboardCommandIfNeeded()
        } catch {
            publishFailure(error.localizedDescription)
        }
    }

    private func transcribePendingKeyboardAudio(_ fileURL: URL) async {
        publishPhase(.processing, partial: "Cleaning up...")
        do {
            let processed = try await transcribeAndClean(
                fileURL: fileURL,
                duration: 1,
                language: ipcStore.loadSnapshot().languageCode,
                tone: ipcStore.loadSnapshot().tone,
                context: ipcStore.loadCommand()?.context ?? settings.defaultContext
            )
            persistDictation(
                raw: processed.raw,
                cleaned: processed.cleaned,
                duration: 1,
                engine: processed.engine
            )
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .completed
            snapshot.finalText = processed.cleaned
            snapshot.partialText = processed.cleaned
            snapshot.engine = processed.engine
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            ipcStore.clearPendingKeyboardAudio()
            DarwinNotifier.post(DarwinNotificationName.result)
            DarwinNotifier.post(DarwinNotificationName.state)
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
            stopMeterPublishing()
            recorder.cancel()
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .cancelled
            snapshot.partialText = ""
            snapshot.finalText = ""
            snapshot.audioLevel = 0
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            ipcStore.publishMeter(level: 0, routeName: audioSession.currentInputRouteName())
            DarwinNotifier.post(DarwinNotificationName.state)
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
            snapshot.languageCode = command.languageCode
            snapshot.tone = command.tone
            snapshot.quietMode = command.quietMode
            snapshot = DictationFlow.recording(
                snapshot: snapshot,
                routeName: audioSession.currentInputRouteName(),
                level: recorder.level
            )
            ipcStore.saveSnapshot(snapshot)
            startMeterPublishing()
            DarwinNotifier.post(DarwinNotificationName.state)
        } catch {
            publishFailure(error.localizedDescription)
        }
    }

    private func finishKeyboardDictation() async {
        stopMeterPublishing()
        guard let result = recorder.stop() else {
            publishFailure("No audio was captured.")
            return
        }
        publishPhase(.processing, partial: "Cleaning up...")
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
            snapshot.audioLevel = 0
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
        let languageCode = LanguageCatalog.sanitizedLanguageCode(language)
        let hints = router.dictionaryHints(from: dictionaryEntries())
        let transcription = try await router.transcribe(
            TranscriptionRequest(
                audio: AudioPayload(fileURL: fileURL, mimeType: "audio/m4a", durationSeconds: duration),
                languageCode: languageCode,
                dictionaryHints: hints,
                quietMode: settings.quietModeDefault,
                diarize: false
            )
        )
        let cleanup = try await router.cleanup(
            CleanupRequest(
                rawText: transcription.text,
                tone: tone,
                context: context,
                dictionary: dictionaryEntries(),
                snippets: snippets(),
                languageCode: languageCode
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

    private func startMeterPublishing() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.publishMeter()
            }
        }
    }

    private func stopMeterPublishing() {
        meterTimer?.invalidate()
        meterTimer = nil
        ipcStore.publishMeter(level: 0, routeName: audioSession.currentInputRouteName())
    }

    private func publishMeter() {
        let route = audioSession.currentInputRouteName()
        ipcStore.publishMeter(level: recorder.level, routeName: route)
        var snapshot = ipcStore.loadSnapshot()
        guard snapshot.phase == .recording else { return }
        snapshot.audioLevel = recorder.level
        snapshot.inputRouteName = route
        snapshot.lastHeartbeat = Date()
        snapshot.updatedAt = Date()
        ipcStore.saveSnapshot(snapshot)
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

    private func fetchModels<T: PersistentModel>(_ descriptor: FetchDescriptor<T>) -> [T] {
        if modelContext == nil, let modelContainer {
            modelContext = modelContainer.mainContext
        }
        guard let modelContext else { return [] }
        return (try? modelContext.fetch(descriptor)) ?? []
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
        publishPersonalizationCache()
    }

    func publishPersonalizationCache() {
        ipcStore.savePersonalization(dictionary: dictionaryEntries(), snippets: snippets())
        ipcStore.publishAppGroupProbe("flowvoice-app-ready")
    }
}

enum AppTab: Hashable {
    case notetaker
    case dictation
    case myVoice
    case scratchpad
}

enum IntentLaunchFlag {
    static let quickNote = "intent.quickNote"
    static let dictation = "intent.dictation"
}
