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
        holdToDictate: Bool = false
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
}

public enum KeychainAccount {
    public static let openAIAPIKey = "openai.apiKey"
    public static let groqAPIKey = "groq.apiKey"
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
        var settings = (try? JSONDecoder().decode(FlowVoiceSettings.self, from: data)) ?? .default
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
