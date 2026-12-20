import AppIntents
import Foundation
import FlowVoiceCore

struct RecordQuickNoteIntent: AppIntent {
    static var title: LocalizedStringResource = "Record Quick Note"
    static var description = IntentDescription("Open FlowVoice and start a quick voice note.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        AppGroupConstants.sharedDefaults.set(true, forKey: "intent.quickNote")
        return .result()
    }
}

struct StartDictationSessionIntent: AppIntent {
    static var title: LocalizedStringResource = "Start Dictation Session"
    static var description = IntentDescription("Start the FlowVoice background dictation session so the keyboard can record immediately.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult {
        AppGroupConstants.sharedDefaults.set(true, forKey: "intent.dictation")
        return .result()
    }
}

struct FlowVoiceShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecordQuickNoteIntent(),
            phrases: [
                "Record a quick note with \(.applicationName)",
                "Start a \(.applicationName) note"
            ],
            shortTitle: "Quick Note",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: StartDictationSessionIntent(),
            phrases: [
                "Start dictation with \(.applicationName)",
                "Prepare \(.applicationName) dictation"
            ],
            shortTitle: "Dictation Session",
            systemImageName: "waveform"
        )
    }
}
