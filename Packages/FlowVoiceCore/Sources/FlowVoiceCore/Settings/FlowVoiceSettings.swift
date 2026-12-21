import Foundation

public struct FlowVoiceSettings: Codable, Hashable, Sendable {
    public var hybridMode: HybridMode
    public var privacyMode: Bool
    public var cloudProvider: CloudProviderKind
    public var openAI: CloudEndpointConfig
    public var groq: CloudEndpointConfig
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
        }
    }

    public var apiKeyAccount: String {
        switch cloudProvider {
        case .openai: return KeychainAccount.openAIAPIKey
        case .groq: return KeychainAccount.groqAPIKey
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        hybridMode = try container.decodeIfPresent(HybridMode.self, forKey: .hybridMode) ?? .auto
        privacyMode = try container.decodeIfPresent(Bool.self, forKey: .privacyMode) ?? false
        cloudProvider = try container.decodeIfPresent(CloudProviderKind.self, forKey: .cloudProvider) ?? .openai
        openAI = try container.decodeIfPresent(CloudEndpointConfig.self, forKey: .openAI) ?? .openAIDefault
        groq = try container.decodeIfPresent(CloudEndpointConfig.self, forKey: .groq) ?? .groqDefault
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
