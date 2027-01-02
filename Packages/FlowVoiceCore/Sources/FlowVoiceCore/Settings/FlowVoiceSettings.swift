import Foundation

public struct FlowVoiceSettings: Codable, Hashable, Sendable {
    public var writingMode: WritingMode = .natural
    public var favourites: [WritingMode] = []
    public var writingInstructions = ""
    public var orderedModes: [WritingMode] {
        WritingMode.allCases.filter { favourites.contains($0) } + WritingMode.allCases.filter { !favourites.contains($0) }
    }
    public static func acceptsShortcutClip(seconds: Double) -> Bool {
        seconds.isFinite && seconds > 0.2 && seconds <= 60.1
    }

    public var allowsShortcutSpeech: Bool {
        speechEngine == .elevenLabs && !privacyMode && hybridMode != .onDeviceOnly
    }
    public var voiceCommands = false
    /// Write Hindi in English letters in every mode except Verbatim.
    public var englishLetters = false
    /// Add words to the dictionary when they are corrected with the keyboard after a dictation.
    public var learnFromCorrections = true
    /// Use a downloaded model in the app in place of Apple Speech. Turned on only once it is set up.
    public var offlineModel = false
    /// Which downloaded model that is.
    public var offlineEngine = OfflineEngine.nemotron
    /// The languages TinyASR listens for, by its own codes. Nil until they are chosen; up to 2.10.0 there were only two.
    public var offlineLanguages: [String]?
    public var tinyLanguages: [String] {
        let known = (offlineLanguages ?? ["en", "hi"]).filter { TinyLanguages.language($0) != nil }
        return known.isEmpty ? ["en", "hi"] : known
    }
    /// Break long dictations into paragraphs.
    public var paragraphs = true
    /// Let the app transcribe keyboard recordings with it. A keyboard has too little memory for the models.
    public var offlineModelInKeyboard = false
    /// The keyboard records through the app, which iOS lets continue while the screen is off.
    public var recordThroughApp = true
    /// How long the app keeps the microphone ready after a dictation. Zero means until it is turned off.
    public var microphoneMinutes = 15
    /// The downloaded model that reads speech, or nil when Apple Speech does.
    public func activeOfflineModel(forKeyboard: Bool) -> OfflineModel? {
        offlineModel && (!forKeyboard || offlineModelInKeyboard) && offlineEngineReads(languageCode) ? offlineEngine.model : nil
    }
    /// Apple Speech reads a language that isn't among TinyASR's chosen ones.
    public func offlineEngineReads(_ languageCode: String) -> Bool {
        offlineEngine == .nemotron || TinyLanguages.covers(tinyLanguages, locale: languageCode)
    }
    public var hybridMode: HybridMode
    public var privacyMode: Bool
    public var cloudProvider: CloudProviderKind
    public var openAI: CloudEndpointConfig
    public var groq: CloudEndpointConfig
    public var custom = CloudEndpointConfig.customDefault
    public var languageCode: String
    public var defaultTone: ToneStyle
    public var defaultContext: ContextPreset
    public var quietModeDefault: Bool
    public var holdToDictate: Bool
    public var speechEngine: SpeechEnginePreference
    public var elevenLabs: ElevenLabsSettings

    public init(
        hybridMode: HybridMode = .auto,
        privacyMode: Bool = false,
        cloudProvider: CloudProviderKind = .openai,
        openAI: CloudEndpointConfig = .openAIDefault,
        groq: CloudEndpointConfig = .groqDefault,
        languageCode: String = LanguageCatalog.defaultLanguageCode,
        defaultTone: ToneStyle = .casual,
        defaultContext: ContextPreset = .none,
        quietModeDefault: Bool = false,
        holdToDictate: Bool = false,
        speechEngine: SpeechEnginePreference = .onDevice,
        elevenLabs: ElevenLabsSettings = .default
    ) {
        self.hybridMode = hybridMode
        self.privacyMode = privacyMode
        self.cloudProvider = cloudProvider
        self.openAI = openAI
        self.groq = groq
        self.languageCode = languageCode
        self.defaultTone = defaultTone
        self.defaultContext = defaultContext
        self.quietModeDefault = quietModeDefault
        self.holdToDictate = holdToDictate
        self.speechEngine = speechEngine
        self.elevenLabs = elevenLabs
    }

    public static let `default` = FlowVoiceSettings()

    public var activeCloudConfig: CloudEndpointConfig {
        switch cloudProvider {
        case .openai: return openAI
        case .groq: return groq
        case .custom:
            var config = custom
            config.baseURL = CloudEndpointConfig.address(custom.baseURL) ?? ""
            return config
        }
    }

    /// A custom service may need no key, but it always needs an address and a model.
    public func cloudReady(key: String) -> Bool {
        guard cloudProvider == .custom else { return !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let config = activeCloudConfig
        return !config.baseURL.isEmpty && !config.chatModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var apiKeyAccount: String {
        switch cloudProvider {
        case .openai: return KeychainAccount.openAIAPIKey
        case .groq: return KeychainAccount.groqAPIKey
        case .custom: return KeychainAccount.customAPIKey
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        writingMode = try container.decodeIfPresent(WritingMode.self, forKey: .writingMode) ?? .natural
        favourites = try container.decodeIfPresent([WritingMode].self, forKey: .favourites) ?? []
        writingInstructions = try container.decodeIfPresent(String.self, forKey: .writingInstructions) ?? ""
        voiceCommands = try container.decodeIfPresent(Bool.self, forKey: .voiceCommands) ?? false
        englishLetters = try container.decodeIfPresent(Bool.self, forKey: .englishLetters) ?? false
        learnFromCorrections = try container.decodeIfPresent(Bool.self, forKey: .learnFromCorrections) ?? true
        offlineModel = try container.decodeIfPresent(Bool.self, forKey: .offlineModel) ?? false
        // A name from a later version must not make all settings unreadable.
        offlineEngine = (try? container.decodeIfPresent(OfflineEngine.self, forKey: .offlineEngine)) ?? .nemotron
        offlineLanguages = (try? container.decodeIfPresent([String].self, forKey: .offlineLanguages)) ?? nil
        paragraphs = try container.decodeIfPresent(Bool.self, forKey: .paragraphs) ?? true
        offlineModelInKeyboard = try container.decodeIfPresent(Bool.self, forKey: .offlineModelInKeyboard) ?? false
        recordThroughApp = try container.decodeIfPresent(Bool.self, forKey: .recordThroughApp) ?? true
        microphoneMinutes = try container.decodeIfPresent(Int.self, forKey: .microphoneMinutes) ?? 15
        hybridMode = try container.decodeIfPresent(HybridMode.self, forKey: .hybridMode) ?? .auto
        privacyMode = try container.decodeIfPresent(Bool.self, forKey: .privacyMode) ?? false
        cloudProvider = try container.decodeIfPresent(CloudProviderKind.self, forKey: .cloudProvider) ?? .openai
        openAI = try container.decodeIfPresent(CloudEndpointConfig.self, forKey: .openAI) ?? .openAIDefault
        groq = try container.decodeIfPresent(CloudEndpointConfig.self, forKey: .groq) ?? .groqDefault
        custom = try container.decodeIfPresent(CloudEndpointConfig.self, forKey: .custom) ?? .customDefault
        openAI.chatModel = CloudEndpointConfig.current(openAI.chatModel)
        groq.chatModel = CloudEndpointConfig.current(groq.chatModel)
        languageCode = try container.decodeIfPresent(String.self, forKey: .languageCode) ?? LanguageCatalog.defaultLanguageCode
        defaultTone = try container.decodeIfPresent(ToneStyle.self, forKey: .defaultTone) ?? .casual
        defaultContext = try container.decodeIfPresent(ContextPreset.self, forKey: .defaultContext) ?? .none
        quietModeDefault = try container.decodeIfPresent(Bool.self, forKey: .quietModeDefault) ?? false
        holdToDictate = try container.decodeIfPresent(Bool.self, forKey: .holdToDictate) ?? false
        speechEngine = try container.decodeIfPresent(SpeechEnginePreference.self, forKey: .speechEngine) ?? .onDevice
        elevenLabs = try container.decodeIfPresent(ElevenLabsSettings.self, forKey: .elevenLabs) ?? .default
    }
}

public enum KeychainAccount {
    public static let openAIAPIKey = "openai.apiKey"
    public static let groqAPIKey = "groq.apiKey"
    public static let customAPIKey = "custom.apiKey"
    public static let elevenLabsAPIKey = "elevenlabs.apiKey"
}

public final class SettingsStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "flowvoice.settings.v1"
    private let lock = NSLock()

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    public static func appGroupStore() -> SettingsStore {
        SettingsStore(defaults: AppGroupConstants.sharedDefaults)
    }

    public func load() -> FlowVoiceSettings {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: key) else {
            var settings = FlowVoiceSettings.default
            settings.languageCode = LanguageCatalog.resolvedDefaultLanguageCode()
            return settings
        }
        guard var settings = try? JSONDecoder().decode(FlowVoiceSettings.self, from: data) else {
            return FlowVoiceSettings(privacyMode: true)
        }
        settings.languageCode = LanguageCatalog.sanitizedLanguageCode(settings.languageCode)
        return settings
    }

    public func save(_ settings: FlowVoiceSettings) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: key)
        }
    }
}

public enum WritingMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case natural = "Natural"
    case professional = "Professional"
    case chat = "WhatsApp"
    case email = "Email"
    case concise = "Concise"
    case hinglish = "Hinglish"
    case verbatim = "Verbatim"

    public var id: String { rawValue }

    public var instruction: String {
        switch self {
        case .natural: return "Follow the selected tone and context."
        case .professional: return "Use clear, professional sentences and expand contractions."
        case .chat: return "Write a friendly, natural chat message. Avoid a formal greeting."
        case .email: return "Write a short email with a greeting and short paragraphs. Never invent a name or signature."
        case .concise: return "Remove wordy introductions and redundancy. Retain every fact, date, amount and request."
        case .hinglish: return "Keep mixed Hindi and English in Latin script. Preserve names and technical terms."
        case .verbatim: return "Keep the speech recognizer’s text without cleanup."
        }
    }
}

public struct WritingPlan: Sendable {
    public static func isFormatting(_ value: String) -> Bool { ["\n", "\n\n", "• "].contains(value) }
    public let mode: WritingMode
    public let text: String
    public let tone: ToneStyle
    public let context: ContextPreset
    public let commandResult: String?
    private let latin: Bool

    public init(_ input: String, mode preference: WritingMode, commands: Bool, englishLetters: Bool = false, tone: ToneStyle, context: ContextPreset) {
        var selected = preference
        var source = input.trimmingCharacters(in: .whitespacesAndNewlines)
        var literal: String?
        if commands && preference != .verbatim {
            let normalized = source.lowercased().trimmingCharacters(in: .punctuationCharacters)
            switch normalized {
            case "flow new paragraph", "flow, new paragraph": literal = "\n\n"
            case "flow new line", "flow, new line": literal = "\n"
            case "flow bullet", "flow, bullet": literal = "• "
            default:
                let options: [(String, WritingMode)] = [("professional", .professional), ("email", .email),
                    ("whatsapp", .chat), ("concise", .concise), ("hinglish", .hinglish), ("verbatim", .verbatim)]
                for (name, option) in options {
                    let pattern = "^flow[, ]+\\s*" + name + "[,:.\\s]+"
                    if let match = source.range(of: pattern, options: [.regularExpression, .caseInsensitive]),
                       match.upperBound < source.endIndex {
                        source = String(source[match.upperBound...])
                        selected = option
                        break
                    }
                }
            }
        }
        // Cleanup would take the words for a correction inside this dictation. The keyboard acts on them.
        if selected != .verbatim, ScratchThat.isCommand(source) { literal = ScratchThat.words }
        self.mode = selected
        self.text = source
        self.commandResult = literal
        self.latin = englishLetters || selected == .hinglish
        switch selected {
        case .natural: self.tone = tone; self.context = context
        case .email: self.tone = .formal; self.context = .email
        case .professional: self.tone = .formal; self.context = .none
        default: self.tone = .casual; self.context = .none
        }
    }

    public func request(dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO], language: String) -> CleanupRequest {
        var value = CleanupRequest(rawText: text, tone: tone, context: context, dictionary: dictionary,
                                   snippets: snippets, languageCode: language)
        value.writingMode = mode
        return value
    }

    public func cleanLocally(dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO], language: String, instructions: String = "") async -> String {
        if let commandResult { return commandResult }
        if mode == .verbatim { return text }
        var input = request(dictionary: dictionary, snippets: snippets, language: language)
        input.localInstructions = String(instructions.prefix(400)).trimmingCharacters(in: .whitespacesAndNewlines)
        if mode != .hinglish, AppleFoundationCleanup.isAvailable,
           let result = try? await AppleFoundationCleanupProvider().cleanup(input),
           !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return finish(result.text, dictionary: dictionary)
        }
        return finish(LocalCleanupEngine().cleanup(input).text, dictionary: dictionary)
    }

    /// The dictionary applies again here, so entries in English letters also correct converted Hindi.
    public func finish(_ candidate: String, dictionary: [DictionaryEntryDTO] = []) -> String {
        if let commandResult { return commandResult }
        if mode == .verbatim { return text }
        var result = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if result.isEmpty { return text }
        if latin, EnglishLetters.hasHindiScript(result) {
            result = DictionaryCorrector().apply(to: EnglishLetters.convert(result), entries: dictionary)
        }
        switch mode {
        case .concise:
            for (pattern, replacement) in [(#"(?i)^(?:I just wanted to (?:say|mention) that|just a quick note to say that)\s+"#, ""),
                (#"(?i)\bin order to\b"#, "to"), (#"(?i)\bat this point in time\b"#, "now"),
                (#"(?i)\bdue to the fact that\b"#, "because"), (#"(?i)\bas soon as possible\b"#, "ASAP")] {
                result = result.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
            }
            if let first = result.first { result = first.uppercased() + String(result.dropFirst()) }
        case .email:
            if result.range(of: #"(?i)^(dear|hello|hi|good morning|good afternoon|good evening)\b"#, options: .regularExpression) == nil {
                result = "Hello,\n\n" + result
            } else if !result.contains("\n"), let comma = result.firstIndex(of: ","),
                      result.distance(from: result.startIndex, to: comma) < 32 {
                result = String(result[...comma]) + "\n\n" + result[result.index(after: comma)...].trimmingCharacters(in: .whitespaces)
            }
        default: break
        }
        return result.isEmpty ? text : result
    }
}

public struct CorrectionPair: Equatable, Sendable {
    public let spoken: String
    public let preferred: String

    // Learn only from explicit edits. Find the shortest changed span.
    public init?(before: String, after: String) {
        var a = before.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var b = after.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        while !a.isEmpty && a.first == b.first { a.removeFirst(); b.removeFirst() }
        while !a.isEmpty && a.last == b.last { a.removeLast(); b.removeLast() }
        guard (1...4).contains(a.count), (1...4).contains(b.count) else { return nil }
        let source = a.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        let target = b.joined(separator: " ").trimmingCharacters(in: .punctuationCharacters)
        guard !source.isEmpty, !target.isEmpty, source != target, source.count <= 64, target.count <= 64,
              source.contains(where: { $0.isLetter }), target.contains(where: { $0.isLetter }) else { return nil }
        spoken = source
        preferred = target
    }
}

public struct DictationActivity {
    public let daily: [Int]
    public let previous: Int
    public var total: Int { daily.reduce(0, +) }
    public var activeDays: Int { daily.filter { $0 > 0 }.count }

    public init(entries: [(Date, Int)], fortnight: Bool, month: Bool = false, now: Date = Date(), calendar: Calendar = .current) {
        let days = month ? 30 : (fortnight ? 14 : 7)
        let today = calendar.startOfDay(for: now)
        var counts = Array(repeating: 0, count: days)
        var prior = 0
        for (date, words) in entries where date <= now && words > 0 {
            guard let age = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: today).day,
                  age >= 0, age < days * 2 else { continue }
            if age < days { counts[days - age - 1] += words }
            else { prior += words }
        }
        daily = counts
        previous = prior
    }
}

public enum KeyboardAutomation {
    private static let key = "keyboard.temporaryStyle"
    public static func set(_ mode: WritingMode?, defaults: UserDefaults = AppGroupConstants.sharedDefaults, now: Date = Date()) {
        guard let mode else { defaults.removeObject(forKey: key); return }
        defaults.set(["style": mode.rawValue, "expiry": now.addingTimeInterval(1800)] as [String: Any], forKey: key)
    }

    public static func current(defaults: UserDefaults = AppGroupConstants.sharedDefaults, now: Date = Date()) -> WritingMode? {
        guard let data = defaults.dictionary(forKey: key), let expiry = data["expiry"] as? Date,
              expiry > now, let value = data["style"] as? String else { return nil }
        return WritingMode(rawValue: value)
    }
}

/// Words and speaking time of the dictations whose length is known. Some have none, such as those
/// synced from a PC with an earlier version, and their words must not count as spoken in no time.
public struct SpeakingPace: Equatable, Sendable {
    public private(set) var words = 0
    public private(set) var seconds = 0.0

    public init(_ entries: [(words: Int, seconds: Double)]) {
        for entry in entries where entry.seconds.isFinite && entry.seconds > 0 {
            words += entry.words
            seconds += entry.seconds
        }
    }

    public var wordsPerMinute: Int? {
        seconds > 0 ? Int((Double(words) / (seconds / 60)).rounded()) : nil
    }

    public func minutesSaved(typingSpeed: Int) -> Int {
        guard typingSpeed > 0 else { return 0 }
        return Int(max(0, Double(words) / Double(typingSpeed) - seconds / 60).rounded())
    }
}
