import AppIntents
import AVFoundation
import UIKit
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
        let output = await plan.cleanLocally(dictionary: [], snippets: [], language: settings.languageCode, instructions: settings.writingInstructions)
        return .result(value: output)
    }
}

struct SetKeyboardStyleIntent: AppIntent {
    static var title: LocalizedStringResource = "Set FlowVoice Keyboard Style"
    static var description = IntentDescription("Apply a keyboard style for up to 30 minutes. Use My default to clear it when an app closes.")
    @Parameter(title: "Style") var style: ShortcutStyle
    func perform() async throws -> some IntentResult {
        KeyboardAutomation.set(style.mode)
        return .result()
    }
}

private struct CaptureIssue: LocalizedError {
    let message: String
    var errorDescription: String? { message }
    init(_ message: String) { self.message = message }
}

struct DictateElevenLabsIntent: AppIntent {
    static var title: LocalizedStringResource = "Dictate with ElevenLabs"
    static var description = IntentDescription("Record in FlowVoice for up to 60 seconds. Finish to send the clip to ElevenLabs and return text. No history entry.")
    static var openAppWhenRun = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Style", default: .preferred) var style: ShortcutStyle

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        for _ in 0..<50 {
            if AppModel.current != nil && UIApplication.shared.applicationState == .active { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let model = AppModel.current, UIApplication.shared.applicationState == .active else {
            throw CaptureIssue("Unlock your phone and open FlowVoice.")
        }
        let settings = model.settingsStore.load()
        guard settings.allowsShortcutSpeech else {
            throw CaptureIssue("Choose ElevenLabs in Transcription. Privacy Mode and On-Device Only block this shortcut.")
        }
        guard let key = try model.secrets.get(account: KeychainAccount.elevenLabsAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { throw CaptureIssue("Save an ElevenLabs key in FlowVoice first.") }
        guard await AVAudioApplication.requestRecordPermission() else {
            throw CaptureIssue("Allow FlowVoice microphone access in Settings.")
        }
        guard !model.recorder.isRecording, model.shortcutStatus == nil, !model.showSettings,
              UIApplication.shared.applicationState == .active,
              UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .flatMap({ $0.windows }).first(where: { $0.isKeyWindow })?.rootViewController?.presentedViewController == nil
        else { throw CaptureIssue("Close any open sheet and finish the current recording before trying again.") }
        model.finishShortcut = false
        model.cancelShortcut = false
        model.shortcutStatus = "Listening"
        let prepared = model.audioSession.isActive
        defer {
            model.shortcutStatus = nil
            if !prepared { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
        }
        let url = try model.recorder.start(quietMode: settings.quietModeDefault, sessionPrepared: prepared)
        defer {
            if model.recorder.fileURL == url && model.recorder.isRecording { model.recorder.cancel() }
            try? FileManager.default.removeItem(at: url)
        }
        for _ in 0..<600 {
            try await Task.sleep(for: .milliseconds(100))
            guard !model.cancelShortcut, UIApplication.shared.applicationState == .active,
                  model.recorder.isRecording, model.recorder.fileURL == url else { throw CancellationError() }
            if model.finishShortcut { break }
        }
        guard model.finishShortcut else { throw CaptureIssue("Recording timed out. Tap Finish within 60 seconds.") }
        guard let clip = model.recorder.stop(), clip.duration > 0.2 else { throw CaptureIssue("No speech recorded.") }
        try Task.checkCancellation()
        guard model.settingsStore.load().allowsShortcutSpeech else { throw CancellationError() }
        model.shortcutStatus = "Transcribing"
        let result = try await ElevenLabsClient().transcribeBatch(settings: settings.elevenLabs, apiKey: key,
            fileURL: url, mimeType: "audio/m4a", languageCode: LanguageCatalog.sanitizedLanguageCode(settings.languageCode),
            diarize: false, keyterms: model.router.dictionaryHints(from: model.dictionaryEntries()))
        guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CaptureIssue("No speech detected.") }
        let plan = WritingPlan(result.text, mode: style.mode ?? settings.writingMode, commands: settings.voiceCommands,
                               tone: settings.defaultTone, context: settings.defaultContext)
        let text = await plan.cleanLocally(dictionary: model.dictionaryEntries(), snippets: model.snippets(),
                                          language: settings.languageCode, instructions: settings.writingInstructions)
        return .result(value: text)
    }
}
