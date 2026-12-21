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

enum ShortcutStyle: String, AppEnum {
    case preferred, professional, concise, email, chat, hinglish
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Writing style"
    static var caseDisplayRepresentations: [ShortcutStyle: DisplayRepresentation] = [
        .preferred: "My default", .professional: "Professional", .concise: "Concise",
        .email: "Email", .chat: "WhatsApp", .hinglish: "Hinglish"
    ]
    var mode: WritingMode? {
        switch self {
        case .preferred: return nil
        case .professional: return .professional
        case .concise: return .concise
        case .email: return .email
        case .chat: return .chat
        case .hinglish: return .hinglish
        }
    }
}

struct FormatFlowTextIntent: AppIntent {
    static var title: LocalizedStringResource = "Format Text with FlowVoice"
    static var description = IntentDescription("Format supplied text on device and return it without adding it to history.")
    @Parameter(title: "Text") var input: String
    @Parameter(title: "Style", default: .preferred) var style: ShortcutStyle

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        let settings = SettingsStore.appGroupStore().load()
        let plan = WritingPlan(input, mode: style.mode ?? settings.writingMode, commands: false,
                               tone: settings.defaultTone, context: settings.defaultContext)
        let output = await plan.cleanLocally(dictionary: [], snippets: [], language: settings.languageCode)
        return .result(value: output)
    }
}
