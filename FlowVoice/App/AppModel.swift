import Foundation
import SwiftData
import SwiftUI
import AVFoundation
import UIKit
import FlowVoiceCore
import OfflineSpeech

@MainActor
final class AppModel: ObservableObject {
    static weak var current: AppModel?
    @Published var shortcutStatus: String?
    var finishShortcut = false
    var cancelShortcut = false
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
            onDeviceSpeech: DeviceSpeechEngine()
        )
        self.keyboardSeen = ipcStore.keyboardHasBeenSeen()
        ipcStore.publishAppGroupProbe("flowvoice-app-ready")
        audioSession.idleMinutes = { [weak self] in self?.settings.microphoneMinutes ?? 15 }
        recorder.onEnd = { [weak self] in self?.audioSession.recordingEnded() }
        startIPCObservers()
        Self.current = self
        OfflineModelStore.all.forEach { $0.start() }
    }

    func attach(container: ModelContainer) {
        modelContainer = container
        attach(context: container.mainContext)
    }

    func attach(context: ModelContext) {
        modelContext = context
        seedIfNeeded(context: context)
    }

    var syncContext: ModelContext? { modelContext }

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

    @Published private(set) var processingIDs: Set<UUID> = []
    @Published var saveFailed = false

    @discardableResult
    func saveChanges(_ context: ModelContext) -> Bool {
        do {
            try context.save()
            saveFailed = false
            AccountSync.shared.afterEdit()
            return true
        } catch {
            saveFailed = true
            lastError = "Changes are unsaved. Keep FlowVoice open and retry. " + error.localizedDescription
            return false
        }
    }

    /// `again` replaces an existing transcript once the new one has arrived.
    func process(meeting: Meeting, in modelContext: ModelContext, again: Bool = false) async {
        guard !processingIDs.contains(meeting.id), !recorder.isRecording else { return }
        processingIDs.insert(meeting.id)
        defer { processingIDs.remove(meeting.id) }
        let earlierState = meeting.processingState
        var transcribed = false
        do {
            if meeting.segments.isEmpty || again {
                guard let name = meeting.audioFileName, name == (name as NSString).lastPathComponent else {
                    throw CocoaError(.fileNoSuchFile)
                }
                let fileURL = AudioFileRecorder.directory.appendingPathComponent(name)
                meeting.processingState = "Transcribing…"
                let transcription = try await router.transcribe(
                    TranscriptionRequest(
                        audio: AudioPayload(fileURL: fileURL, mimeType: "audio/m4a", durationSeconds: meeting.durationSeconds),
                        languageCode: meeting.languageCode,
                        dictionaryHints: router.dictionaryHints(from: dictionaryEntries()),
                        diarize: settings.elevenLabs.speakerDiarizationInNotetaker
                    )
                )
                guard !transcription.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !transcription.segments.isEmpty else {
                    throw FlowVoiceAIError.onDeviceUnavailable("No speech recognised. The recording was kept.")
                }
                let segments: [TranscriptSegmentDTO]
                if transcription.segments.isEmpty {
                    segments = [
                        TranscriptSegmentDTO(
                            speakerLabel: "Speaker",
                            text: transcription.text,
                            startTime: 0,
                            endTime: meeting.durationSeconds
                        )
                    ]
                } else {
                    segments = transcription.segments.map {
                        TranscriptSegmentDTO(
                            speakerLabel: $0.speakerLabel ?? "Speaker",
                            text: $0.text,
                            startTime: $0.startTime,
                            endTime: $0.endTime
                        )
                    }
                }
                let words = dictionaryEntries()
                for old in meeting.segments { modelContext.delete(old) }
                meeting.segments.removeAll()
                transcribed = true
                for part in segments {
                    var text = part.text
                    if settings.englishLetters, EnglishLetters.hasHindiScript(text) {
                        // Entries in Hindi script apply before the conversion, the others after it.
                        let corrector = DictionaryCorrector()
                        text = corrector.apply(to: EnglishLetters.convert(corrector.apply(to: text, entries: words)), entries: words)
                    }
                    let stored = TranscriptSegment(speakerLabel: part.speakerLabel, text: text,
                                                   startTime: part.startTime, endTime: part.endTime)
                    meeting.segments.append(stored)
                }
            }
            meeting.processingState = "Preparing summary…"
            try modelContext.save()
            let segments = meeting.dto.segments
            let analysis = try await router.analyzeMeeting(
                MeetingAnalysisRequest(
                    title: meeting.title,
                    transcript: segments.map(\.text).joined(separator: "\n"),
                    segments: segments,
                    dictionary: dictionaryEntries()
                )
            )
            if !again, !UpcomingMeetings.keepsName(meeting.id) { meeting.title = analysis.title }
            meeting.summary = analysis.summary
            meeting.takeaways = analysis.takeaways
            meeting.processingState = analysis.engine == .cloud ? "ready · cloud" : "ready · on-device"
            meeting.actionItems.forEach { modelContext.delete($0) }
            for item in analysis.actionItems {
                let stored = ActionItem(
                    title: item.title,
                    owner: item.owner,
                    dueDate: item.dueDate,
                    sourceExcerpt: item.sourceExcerpt
                )
                meeting.actionItems.append(stored)
            }
            try modelContext.save()
        } catch {
            if again, !transcribed { meeting.processingState = earlierState }
            else { meeting.processingState = meeting.segments.isEmpty ? "Transcription interrupted" : "Summary interrupted" }
            lastError = error.localizedDescription
            saveChanges(modelContext)
        }
    }

    func importKeyboardHistory() {
        let defaults = AppGroupConstants.sharedDefaults
        if defaults.bool(forKey: KeyboardHistoryInbox.failureKey) {
            lastError = "A keyboard entry could not be saved. Check Full Access and available storage."
            defaults.removeObject(forKey: KeyboardHistoryInbox.failureKey)
        }
        guard let root = AppGroupConstants.containerURL, let context = modelContext else { return }
        importLearnedWords(LearnedInbox(root: root), context)
        let inbox = KeyboardHistoryInbox(root: root)
        do {
            for id in try inbox.pendingIDs() {
                do {
                    let query = FetchDescriptor<DictationRecord>(predicate: #Predicate { $0.id == id })
                    if try context.fetch(query).isEmpty {
                        let row = try inbox.read(id)
                        context.insert(DictationRecord(id: id, rawText: row.rawText, cleanedText: row.cleanedText,
                            languageCode: row.languageCode, tone: row.tone, engine: row.engine,
                            durationSeconds: row.durationSeconds, wordCount: row.wordCount, createdAt: row.createdAt))
                    }
                    guard saveChanges(context) else { return }
                    try inbox.acknowledge(id)
                } catch {
                    lastError = "A keyboard entry is pending. FlowVoice will retry when reopened."
                }
            }
        } catch { lastError = error.localizedDescription }
    }

    /// Adds words the keyboard learned from corrections to the dictionary.
    private func importLearnedWords(_ inbox: LearnedInbox, _ context: ModelContext) {
        let pending = inbox.pending()
        guard !pending.isEmpty else { return }
        do {
            for (name, lesson) in pending {
                let stored = try context.fetch(FetchDescriptor<DictionaryEntry>(sortBy: [SortDescriptor(\.term)]))
                let changed = SpellingLearner.apply(lesson, to: stored.map(\.dto))
                let kept = Dictionary(changed.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for entry in stored {
                    if let next = kept[entry.id] {
                        if next.spokenForms != entry.spokenForms { entry.spokenForms = next.spokenForms }
                    } else { context.delete(entry) }
                }
                let known = Set(stored.map(\.id))
                for new in changed where !known.contains(new.id) {
                    context.insert(DictionaryEntry(id: new.id, term: new.term, spokenForms: new.spokenForms, createdAt: new.createdAt))
                }
                guard saveChanges(context) else { return }
                try inbox.remove(name)
            }
            publishPersonalizationCache()
        } catch { lastError = "Learned words are pending. FlowVoice will retry when reopened." }
    }

    @discardableResult
    func persistDictation(
        raw: String,
        cleaned: String,
        duration: TimeInterval,
        engine: AIEngineKind
    ) -> Bool {
        guard KeyboardHistoryInbox.enabled, !WritingPlan.isFormatting(cleaned) else { return true }
        guard let modelContext else { return false }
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
        return saveChanges(modelContext)
    }

    func handleOpenURL(_ url: URL) {
        guard url.scheme == AppGroupConstants.urlScheme else { return }
        if url.host == "dictate" || url.path.contains("dictate") {
            pendingDictationSession = true
            AppOpening.end()
            let opened = Date()
            Task {
                await beginDictationSessionFromKeyboard()
                // Only when the microphone is on: a problem has to stay on the screen.
                if audioSession.isListening { await ReturnToApp.shared.go(opened: opened) }
            }
        } else if url.host == "note" {
            pendingQuickNote = true
            selectedTab = .scratchpad
        } else if url.host == "settings" {
            showSettings = true
        }
    }

    /// Set for a moment after the microphone switch was used.
    @Published private(set) var microphoneNotice: Bool?

    /// The switch at the top of the app. While it is on, the keyboard records without opening the app.
    func setKeyboardMicrophone(_ on: Bool) async {
        guard !audioSession.isCapturing, !recorder.isRecording, !openingKeyboard else { return }
        if on {
            guard await PermissionService.requestAll() else {
                lastError = "Allow Microphone and Speech Recognition for FlowVoice in the Settings app, then try again."
                return
            }
            do { try audioSession.startListening(quietMode: settings.quietModeDefault) } catch {
                lastError = "The microphone could not start. End any call, then try again."
                return
            }
        } else {
            audioSession.deactivate()
        }
        microphoneNotice = on
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        if microphoneNotice == on { microphoneNotice = nil }
    }

    private var openingKeyboard = false
    private var captureIsInstruction = false
    /// The dictation being recorded or transcribed. The shared state can hold an older one's identity when the keyboard
    /// writes at the same moment, and the keyboard would then take the new text for one that it has typed already.
    private var captureID: UUID?
    private var keyboardRecording: URL?

    func beginDictationSessionFromKeyboard() async {
        guard shortcutStatus == nil, !openingKeyboard else { return }
        openingKeyboard = true
        defer { openingKeyboard = false }
        for _ in 0..<40 {
            if UIApplication.shared.applicationState == .active { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard UIApplication.shared.applicationState == .active else {
            publishFailure("Open FlowVoice and keep it visible to start the microphone.")
            return
        }
        if let name = ipcStore.loadPendingKeyboardAudio(),
           RecordingFile.isRecordingName(name), let container = AppGroupConstants.containerURL {
            guard FileManager.default.fileExists(atPath: container.appendingPathComponent(name).path) else {
                ipcStore.clearPendingKeyboardAudio()
                publishFailure("The previous recording is unavailable. Tap the mic to start again.")
                return
            }
            lastProcessedCommandID = ipcStore.loadCommand()?.id
            await transcribePendingKeyboardAudio(container.appendingPathComponent(name))
            return
        }
        guard !audioSession.isCapturing else { return }
        guard !recorder.isRecording else {
            publishFailure("FlowVoice is already recording. Finish that recording first.")
            return
        }
        selectedTab = .dictation
        let granted = await PermissionService.requestAll()
        guard granted else {
            publishFailure("Microphone or speech permission is required.")
            return
        }
        do {
            let quiet = settings.quietModeDefault
            do { try audioSession.startListening(quietMode: quiet) } catch {
                // iOS can refuse the microphone for a moment while it switches between apps.
                try await Task.sleep(nanoseconds: 400_000_000)
                try audioSession.startListening(quietMode: quiet)
            }
            var snapshot = ipcStore.loadSnapshot()
            let keyboardRecords = snapshot.phase == .recording
            snapshot = DictationFlow.appOpened(
                snapshot: snapshot, command: ipcStore.loadCommand(), done: lastProcessedCommandID,
                routeName: audioSession.currentInputRouteName()
            )
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.state)
            // Words said to the keyboard while the app was still opening belong to this dictation.
            if keyboardRecords, snapshot.phase == .ready, let open = ipcStore.loadOpenRecording() {
                keyboardRecording = AppGroupConstants.containerURL?.appendingPathComponent(open.fileName)
            }
            await processKeyboardCommandIfNeeded(fromLaunch: true)
            keyboardRecording = nil
        } catch {
            handleAudioFailure(error)
        }
    }

    private func transcribePendingKeyboardAudio(_ fileURL: URL) async {
        publishPhase(.processing, partial: "Cleaning up...")
        do {
            let asset = AVURLAsset(url: fileURL)
            let seconds = (try? await asset.load(.duration))?.seconds ?? 0
            let duration = seconds.isFinite && seconds > 0 ? seconds : 0
            let processed = try await transcribeAndClean(
                fileURL: fileURL,
                duration: duration,
                language: ipcStore.loadSnapshot().languageCode,
                tone: ipcStore.loadSnapshot().tone,
                context: ipcStore.loadCommand()?.context ?? settings.defaultContext,
                keyboard: true
            )
            // "Scratch that" is for the keyboard to act on, so it is no dictation to keep.
            guard ScratchThat.isCommand(processed.cleaned) || persistDictation(
                raw: processed.raw,
                cleaned: processed.cleaned,
                duration: duration,
                engine: processed.engine
            ) else { return publishFailure("Could not save dictation. Retry in FlowVoice.") }
            try? FileManager.default.removeItem(at: fileURL)
            #if MICCHECK
            // As long as a service on the internet can take, so scripts/mic-check can put the keyboard away meanwhile.
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            #endif
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .completed
            if let captureID { snapshot.sessionID = captureID }
            captureID = nil
            snapshot.finalText = processed.cleaned
            snapshot.partialText = processed.cleaned
            snapshot.engine = processed.engine
            snapshot.audioLevel = 0
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            ipcStore.clearPendingKeyboardAudio()
            DarwinNotifier.post(DarwinNotificationName.result)
            DarwinNotifier.post(DarwinNotificationName.state)
        } catch {
            if KeyboardSpeechOutcome.isEmpty(error) {
                ipcStore.clearPendingKeyboardAudio()
                return endSilentKeyboardSession(fileURL)
            }
            publishFailure("Couldn’t transcribe. Your recording is saved. Tap Open FlowVoice to try again. (\(error.localizedDescription))")
        }
    }

    func processKeyboardCommandIfNeeded(fromLaunch: Bool = false) async {
        guard shortcutStatus == nil else { return }
        guard let command = ipcStore.loadCommand() else { return }
        if command.id == lastProcessedCommandID { return }
        if command.kind == .start {
            let state = ipcStore.loadSnapshot()
            guard !audioSession.isCapturing,
                  !recorder.isRecording,
                  command.isFresh,
                  fromLaunch ? state.phase == .ready : (!openingKeyboard && audioSession.isListening && state.phase == .recording && state.isContainerReady)
            else { return }
        }
        lastProcessedCommandID = command.id
        switch command.kind {
        case .start:
            await startKeyboardDictation(command)
        case .stop:
            await finishKeyboardDictation()
        case .cancel:
            cancelKeyboardDictation()
        case .undo, .ping:
            break
        }
    }

    private func startKeyboardDictation(_ command: DictationCommand) async {
        do {
            guard let container = AppGroupConstants.containerURL else { throw CocoaError(.fileNoSuchFile) }
            try audioSession.beginCapture(OpenRecording(fileName: RecordingFile.newName(), sessionID: command.id), in: container,
                                          after: keyboardRecording.flatMap(RecordingFile.spoken))
            if let keyboardRecording { try? FileManager.default.removeItem(at: keyboardRecording) }
            captureIsInstruction = command.isInstruction == true
            captureID = command.id
            var snapshot = ipcStore.loadSnapshot()
            snapshot.sessionID = command.id
            snapshot.languageCode = command.languageCode
            snapshot.tone = command.tone
            snapshot.quietMode = command.quietMode
            snapshot = DictationFlow.recording(
                snapshot: snapshot,
                routeName: audioSession.currentInputRouteName(),
                level: audioSession.level
            )
            ipcStore.saveSnapshot(snapshot)
            startMeterPublishing()
            DarwinNotifier.post(DarwinNotificationName.state)
        } catch {
            handleAudioFailure(error)
        }
    }

    func cancelKeyboardDictation() {
        captureID = nil
        stopMeterPublishing()
        audioSession.cancelCapture()
        ipcStore.saveOpenRecording(nil)
        var snapshot = ipcStore.loadSnapshot()
        snapshot.phase = .cancelled
        snapshot.partialText = ""
        snapshot.finalText = ""
        snapshot.audioLevel = 0
        snapshot.updatedAt = Date()
        ipcStore.saveSnapshot(snapshot)
        DarwinNotifier.post(DarwinNotificationName.state)
    }

    func finishKeyboardDictation() async {
        stopMeterPublishing()
        var recording = audioSession.endCapture()
        // The app was restarted while it recorded.
        if recording == nil, let open = ipcStore.loadOpenRecording(), let container = AppGroupConstants.containerURL {
            let url = container.appendingPathComponent(open.fileName)
            let seconds = RecordingFile.repair(url)
            if seconds > 0 { recording = (url, seconds) }
        }
        guard let result = recording, !RecordingFile.isSilent(result.url) else {
            ipcStore.saveOpenRecording(nil)
            endSilentKeyboardSession(recording?.url)
            return
        }
        if captureIsInstruction {
            ipcStore.saveOpenRecording(nil)
            return await transcribeInstruction(result.url)
        }
        // Kept for another try until the text is saved.
        ipcStore.savePendingKeyboardAudio(fileName: result.url.lastPathComponent)
        ipcStore.saveOpenRecording(nil)
        await transcribePendingKeyboardAudio(result.url)
    }

    /// An instruction for editing selected text goes back to the keyboard as spoken.
    private func transcribeInstruction(_ url: URL) async {
        captureIsInstruction = false
        publishPhase(.processing, partial: "Editing...")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let result = try await router.transcribe(TranscriptionRequest(
                audio: AudioPayload(fileURL: url, mimeType: "audio/wav", durationSeconds: 0),
                languageCode: LanguageCatalog.sanitizedLanguageCode(settings.languageCode),
                dictionaryHints: router.dictionaryHints(from: dictionaryEntries()),
                quietMode: settings.quietModeDefault, diarize: false))
            var snapshot = ipcStore.loadSnapshot()
            snapshot.phase = .completed
            if let captureID { snapshot.sessionID = captureID }
            captureID = nil
            snapshot.finalText = result.text
            snapshot.audioLevel = 0
            snapshot.updatedAt = Date()
            ipcStore.saveSnapshot(snapshot)
            DarwinNotifier.post(DarwinNotificationName.result)
        } catch {
            endSilentKeyboardSession(nil)
        }
    }

    private func endSilentKeyboardSession(_ url: URL?) {
        if let url { try? FileManager.default.removeItem(at: url) }
        var state = ipcStore.loadSnapshot()
        state.phase = .idle
        state.finalText = ""
        state.partialText = ""
        state.errorMessage = nil
        state.audioLevel = 0
        state.updatedAt = Date()
        ipcStore.saveSnapshot(state)
        DarwinNotifier.post(DarwinNotificationName.state)
    }

    func transcribeAndClean(
        fileURL: URL,
        duration: TimeInterval,
        language: String,
        tone: ToneStyle,
        context: ContextPreset,
        keyboard: Bool = false
    ) async throws -> (raw: String, cleaned: String, engine: AIEngineKind, segments: [TranscriptionSegmentResult]) {
        let languageCode = LanguageCatalog.sanitizedLanguageCode(language)
        let hints = router.dictionaryHints(from: dictionaryEntries())
        let transcription = try await router.transcribe(
            TranscriptionRequest(
                audio: AudioPayload(fileURL: fileURL, mimeType: fileURL.pathExtension == "wav" ? "audio/wav" : "audio/m4a", durationSeconds: duration),
                languageCode: languageCode,
                dictionaryHints: hints,
                quietMode: settings.quietModeDefault,
                diarize: false
            )
        )
        guard !transcription.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw FlowVoiceAIError.emptyTranscript }
        let selected = keyboard ? settingsStore.load() : settings
        let plan = WritingPlan(transcription.text, mode: (keyboard ? KeyboardAutomation.current() : nil) ?? selected.writingMode, commands: selected.voiceCommands && (keyboard || context != .notes), englishLetters: selected.englishLetters,
                               tone: tone, context: context)
        var cleaned = await plan.cleanLocally(dictionary: dictionaryEntries(), snippets: snippets(), language: languageCode, instructions: selected.writingInstructions)
        if selected.paragraphs, plan.mode != .verbatim, plan.commandResult == nil {
            cleaned = Paragraphs.add(to: cleaned, language: LanguageCatalog.twoLetters(transcription.languageCode) ?? languageCode)
        }
        if keyboard {
            AppGroupConstants.sharedDefaults.set(transcription.engine == .cloud ? "ElevenLabs · Batch"
                : OfflineEngine.allCases.contains { $0.model.providerName == transcription.providerName } ? transcription.providerName : "Apple Speech · On device", forKey: KeyboardSpeechOutcome.lastProviderKey)
        }
        return (transcription.text, cleaned, .onDevice, transcription.segments)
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
        ipcStore.publishMeter(level: audioSession.level, routeName: route)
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

    private func handleAudioFailure(_ error: Error) {
        audioSession.deactivate()
        if (error as NSError).code == 560557684 {
            lastProcessedCommandID = nil
            publishFailure("iOS interrupted the microphone. End any call, then tap Open FlowVoice and keep it visible until recording starts.")
        } else {
            publishFailure(error.localizedDescription)
        }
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
        do { return try modelContext.fetch(descriptor) } catch { lastError = error.localizedDescription; return [] }
    }

    private func seedIfNeeded(context: ModelContext) {
        // Examples are for a first launch. A synced iPhone may be empty on purpose.
        guard !AccountSync.shared.linked else { return }
        guard let dictionaryCount = try? context.fetchCount(FetchDescriptor<DictionaryEntry>()),
              let snippetCount = try? context.fetchCount(FetchDescriptor<VoiceSnippet>()) else {
            lastError = "Could not read your dictionary. Reopen FlowVoice to retry."
            return
        }
        if dictionaryCount == 0 {
            context.insert(DictionaryEntry(term: "FlowVoice", spokenForms: ["flow voice"]))
        }
        if snippetCount == 0 {
            context.insert(VoiceSnippet(triggerPhrase: "my email", templateText: "hello@example.com"))
        }
        saveChanges(context)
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
