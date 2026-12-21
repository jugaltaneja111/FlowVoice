import SwiftUI
import SwiftData
import FlowVoiceCore

@main
struct FlowVoiceApp: App {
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
                .modelContainer(container)
                .environmentObject(model)
                .preferredColorScheme(appearance == "system" ? nil : (appearance == "dark" ? .dark : .light))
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
