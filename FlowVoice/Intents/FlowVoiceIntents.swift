import AppIntents
import AVFoundation
import UniformTypeIdentifiers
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
        let plan = WritingPlan(input, mode: style.mode ?? settings.writingMode, commands: false, englishLetters: settings.englishLetters,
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
    static var description = IntentDescription("Record in FlowVoice for up to 60 seconds. Finish to send the clip to ElevenLabs and return text. Saves to Dictation when history is enabled.")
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
        let output = try await ShortcutSpeech.transcribe(url: url, duration: clip.duration, model: model,
            settings: settings, style: style, key: key)
        return .result(value: output)
    }
}

@MainActor
private enum ShortcutSpeech {
    static func transcribe(url: URL, duration: TimeInterval, model: AppModel, settings: FlowVoiceSettings,
                           style: ShortcutStyle, key: String) async throws -> String {
        try Task.checkCancellation()
        let current = model.settingsStore.load()
        guard current.allowsShortcutSpeech, current.elevenLabs.region == settings.elevenLabs.region else {
            throw CaptureIssue("Speech settings changed. Check ElevenLabs and privacy settings before retrying.")
        }
        let louder = settings.quietModeDefault ? QuietSpeech.louder(url) : nil
        defer { if let louder { try? FileManager.default.removeItem(at: louder) } }
        let result = try await ElevenLabsClient().transcribeBatch(settings: settings.elevenLabs, apiKey: key,
            fileURL: louder ?? url, mimeType: louder == nil ? "audio/m4a" : "audio/wav", languageCode: LanguageCatalog.sanitizedLanguageCode(settings.languageCode),
            diarize: false, keyterms: model.router.dictionaryHints(from: model.dictionaryEntries()))
        guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw CaptureIssue("No speech detected.") }
        let plan = WritingPlan(result.text, mode: style.mode ?? settings.writingMode, commands: settings.voiceCommands, englishLetters: settings.englishLetters,
                               tone: settings.defaultTone, context: settings.defaultContext)
        let text = await plan.cleanLocally(dictionary: model.dictionaryEntries(), snippets: model.snippets(),
                                          language: settings.languageCode, instructions: settings.writingInstructions)
        try Task.checkCancellation()
        guard model.persistDictation(raw: result.text, cleaned: text, duration: duration, engine: .cloud) else {
            throw CaptureIssue("Transcription completed but history could not be saved. Check storage in FlowVoice.")
        }
        return text
    }
}

struct TranscribeFlowAudioIntent: AppIntent {
    static var title: LocalizedStringResource = "Transcribe Audio with ElevenLabs"
    static var description = IntentDescription("Send up to 60 seconds from Record Audio to ElevenLabs. Return text and save to Dictation when history is enabled.")
    static var openAppWhenRun = false
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    @Parameter(title: "Audio") var audio: IntentFile
    @Parameter(title: "Style", default: .preferred) var style: ShortcutStyle

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let model = AppModel.current else { throw CaptureIssue("Open FlowVoice once to finish setup.") }
        let settings = model.settingsStore.load()
        guard settings.allowsShortcutSpeech else {
            throw CaptureIssue("Choose ElevenLabs in Transcription. Privacy Mode and On-Device Only block this shortcut.")
        }
        guard let key = try model.secrets.get(account: KeychainAccount.elevenLabsAPIKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { throw CaptureIssue("Save an ElevenLabs key in FlowVoice first.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ext = (audio.filename as NSString).pathExtension.lowercased()
        let suffix = ["wav", "aif", "aiff", "mp3", "aac", "caf", "flac"].contains(ext) ? ext : "m4a"
        let input = folder.appendingPathComponent("input").appendingPathExtension(suffix)
        let access = audio.fileURL?.startAccessingSecurityScopedResource() ?? false
        defer { if access { audio.fileURL?.stopAccessingSecurityScopedResource() } }
        let bytes = audio.data
        guard !bytes.isEmpty, bytes.count <= 25_000_000 else { throw CaptureIssue("Choose a non-empty recording under 25 MB.") }
        try bytes.write(to: input, options: .completeFileProtection)
        let asset = AVURLAsset(url: input)
        let duration = try await asset.load(.duration).seconds
        guard FlowVoiceSettings.acceptsShortcutClip(seconds: duration) else {
            throw CaptureIssue("Use a recording between one and 60 seconds.")
        }
        let output = folder.appendingPathComponent("speech.m4a")
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
            throw CaptureIssue("Unable to read audio. Use Record Audio in Shortcuts.")
        }
        session.outputURL = output
        session.outputFileType = .m4a
        session.metadata = []
        await session.export()
        guard session.status == .completed else { throw CaptureIssue("Audio conversion failed. Try Record Audio in Shortcuts.") }
        let text = try await ShortcutSpeech.transcribe(url: output, duration: duration, model: model,
                                                       settings: settings, style: style, key: key)
        return .result(value: text)
    }
}
