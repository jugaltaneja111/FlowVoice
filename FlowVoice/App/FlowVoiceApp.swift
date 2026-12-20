import SwiftUI
import SwiftData
import FlowVoiceCore

@main
struct FlowVoiceApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootTabView()
                .environmentObject(model)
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
                    }
                }
        }
        .modelContainer(Self.makeContainer())
    }

    private func consumeIntentFlags() {
        let defaults = AppGroupConstants.sharedDefaults
        if defaults.bool(forKey: IntentLaunchFlag.quickNote) {
            defaults.set(false, forKey: IntentLaunchFlag.quickNote)
            model.pendingQuickNote = true
            model.selectedTab = .notes
        }
        if defaults.bool(forKey: IntentLaunchFlag.dictation) {
            defaults.set(false, forKey: IntentLaunchFlag.dictation)
            Task { await model.beginDictationSessionFromKeyboard() }
        }
    }

    private static func makeContainer() -> ModelContainer {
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
        let configuration: ModelConfiguration
        if let containerURL = AppGroupConstants.containerURL {
            let storeURL = containerURL.appendingPathComponent("FlowVoice.store")
            configuration = ModelConfiguration(schema: schema, url: storeURL)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        }
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
    }
}
