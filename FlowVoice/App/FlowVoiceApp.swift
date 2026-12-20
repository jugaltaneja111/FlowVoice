import SwiftUI
import SwiftData
import FlowVoiceCore

@main
struct FlowVoiceApp: App {
    @StateObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    private let container: ModelContainer

    init() {
        let container = Self.makeContainer()
        let model = AppModel()
        model.attach(container: container)
        _model = StateObject(wrappedValue: model)
        self.container = container
    }

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(model)
                .preferredColorScheme(.light)
                .onOpenURL { url in
                    model.handleOpenURL(url)
                }
                .onAppear {
                    consumeIntentFlags()
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        consumeIntentFlags()
                        model.keyboardSeen = model.ipcStore.keyboardHasBeenSeen()
                        Task { await model.processKeyboardCommandIfNeeded() }
                    }
                }
        }
        .modelContainer(container)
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

    static func makeContainer() -> ModelContainer {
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
        }
        configurations.append(ModelConfiguration(schema: schema, isStoredInMemoryOnly: false))
        configurations.append(ModelConfiguration(schema: schema, isStoredInMemoryOnly: true))

        for configuration in configurations {
            if let container = try? ModelContainer(for: schema, configurations: [configuration]) {
                return container
            }
        }
        return try! ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
    }
}
