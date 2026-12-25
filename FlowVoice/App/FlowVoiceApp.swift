import SwiftUI
import SwiftData
import FlowVoiceCore

@main
@MainActor struct FlowVoiceApp: App {
    @UIApplicationDelegateAdaptor(FlowVoiceDelegate.self) private var delegate
    @AppStorage("flowvoice.appearance") private var appearance = "system"
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer?

    init() {
        let container = Self.makeContainer()
        let model = AppModel()
        if let container { model.attach(container: container) }
        _model = StateObject(wrappedValue: model)
        self.container = container
    }

    var body: some Scene {
        WindowGroup {
            if let container {
            RootTabView()
                .disabled(model.shortcutStatus != nil)
                .overlay {
                    if let status = model.shortcutStatus {
                        ZStack {
                            Color.black.opacity(0.35).ignoresSafeArea()
                            VStack(spacing: 18) {
                                Image(systemName: "waveform").font(.largeTitle).foregroundStyle(.indigo)
                                Text(status).font(.title2.bold())
                                if status == "Listening" {
                                    Text("Tap Finish within 60 seconds to send this recording to ElevenLabs.").multilineTextAlignment(.center)
                                    HStack {
                                        Button("Cancel", role: .cancel) { model.cancelShortcut = true }.buttonStyle(.bordered)
                                        Button("Finish") { model.finishShortcut = true }.buttonStyle(.borderedProminent)
                                    }
                                } else { ProgressView() }
                            }.padding(28).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28)).padding()
                        }
                    }
                }
                .overlay { KeyboardRecordingScreen(audio: model.audioSession) }
                .modelContainer(container)
                .environmentObject(model)
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
                .task(id: scenePhase) {
                    // Sync when the app opens and every minute while it stays open.
                    while scenePhase == .active, !Task.isCancelled {
                        // Its own task, so leaving the app does not cut a sync short.
                        await Task { await AccountSync.shared.quietly() }.value
                        try? await Task.sleep(nanoseconds: 60_000_000_000)
                    }
                }
                .onOpenURL { url in
                    model.handleOpenURL(url)
                }
                .onAppear {
                    model.importKeyboardHistory()
                    consumeIntentFlags()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        let fresh = model.settingsStore.load()
                        model.settings.writingMode = fresh.writingMode
                        model.settings.defaultTone = fresh.defaultTone
                        model.settings.speechEngine = fresh.speechEngine
                        model.router.updateSettings(model.settings)
                        model.importKeyboardHistory()
                        consumeIntentFlags()
                        model.keyboardSeen = model.ipcStore.keyboardHasBeenSeen()
                        Task { await model.processKeyboardCommandIfNeeded() }
                    }
                }
            } else {
                ContentUnavailableView("Storage unavailable", systemImage: "externaldrive.badge.exclamationmark", description: Text("Unlock the phone, check storage and reopen FlowVoice. Your existing store was left in place."))
            }
        }
    }

    private func consumeIntentFlags() {
        let defaults = AppGroupConstants.sharedDefaults
        if defaults.bool(forKey: IntentLaunchFlag.quickNote) {
            defaults.set(false, forKey: IntentLaunchFlag.quickNote)
            model.pendingQuickNote = true
            model.selectedTab = .scratchpad
        }
        if defaults.bool(forKey: IntentLaunchFlag.dictation) {
            defaults.set(false, forKey: IntentLaunchFlag.dictation)
            Task { await model.beginDictationSessionFromKeyboard() }
        }
    }

    static func makeContainer() -> ModelContainer? {
        let schema = Schema([
            Meeting.self,
            TranscriptSegment.self,
            ActionItem.self,
            MeetingHighlight.self,
            QuickNote.self,
            DictionaryEntry.self,
            VoiceSnippet.self,
            DictationRecord.self
        ])

        var configurations: [ModelConfiguration] = []
        if let containerURL = AppGroupConstants.containerURL {
            try? FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
            let storeURL = containerURL.appendingPathComponent("FlowVoice.store")
            configurations.append(ModelConfiguration(schema: schema, url: storeURL))
        } else {
            configurations.append(ModelConfiguration(schema: schema, isStoredInMemoryOnly: false))
        }
        return try? ModelContainer(for: schema, configurations: configurations)
    }
}
