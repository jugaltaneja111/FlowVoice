import Foundation

public enum SpeechEnginePreference: String, Codable, CaseIterable, Sendable, Identifiable {
    case onDevice
    case elevenLabs

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .onDevice: return "On this iPhone"
        case .elevenLabs: return "ElevenLabs Scribe"
        }
    }

    public var shortName: String {
        switch self {
        case .onDevice: return "On-device"
        case .elevenLabs: return "ElevenLabs"
        }
    }
}

public enum ElevenLabsKeyboardMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case realtime
    case batch

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .realtime: return "Realtime Streaming (WebSocket)"
        case .batch: return "Batch Upload (REST)"
        }
    }
}

public enum ElevenLabsRegion: String, Codable, CaseIterable, Sendable, Identifiable {
    case global
    case india
    case unitedStates
    case europe
    case singapore

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .global: return "Global"
        case .india: return "India"
        case .unitedStates: return "US"
        case .europe: return "EU"
        case .singapore: return "Singapore"
        }
    }

    public var host: String {
        switch self {
        case .global: return "api.elevenlabs.io"
        case .india: return "api.in.residency.elevenlabs.io"
        case .unitedStates: return "api.us.elevenlabs.io"
        case .europe: return "api.eu.residency.elevenlabs.io"
        case .singapore: return "api.sg.residency.elevenlabs.io"
        }
    }

    public var httpsBaseURL: String { "https://\(host)" }
    public var websocketBaseURL: String { "wss://\(host)" }
}

public enum ElevenLabsModelCatalog {
    public static let realtimePresets = ["scribe_v3_live", "scribe_v2_realtime"]
    public static let batchPresets = ["scribe_v3", "scribe_v2", "scribe_v2_medical"]
    public static let defaultRealtimeModel = "scribe_v3_live"
    public static let defaultBatchModel = "scribe_v3"

    public static func isRealtimeModelID(_ modelID: String) -> Bool {
        let id = modelID.lowercased()
        return id.contains("live") || id.contains("realtime")
    }

    public static func isSpeechToTextModel(_ model: ElevenLabsDiscoveredModel) -> Bool {
        let id = model.modelID.lowercased()
        if id.contains("scribe") { return true }
        if model.canDoSpeechToText == true { return true }
        if model.canDoTextToSpeech == true { return false }
        let description = (model.description ?? "").lowercased()
        if description.contains("speech to text") || description.contains("speech-to-text") || description.contains("transcri") {
            return true
        }
        return false
    }

    public static func discoveredSpeechToTextIDs(from models: [ElevenLabsDiscoveredModel]) -> [String] {
        uniquePreservingOrder(models.filter(isSpeechToTextModel).map(\.modelID))
    }

    public static func realtimeChoices(discovered: [String]) -> [String] {
        uniquePreservingOrder(realtimePresets + discovered.filter(isRealtimeModelID))
    }

    public static func batchChoices(discovered: [String]) -> [String] {
        uniquePreservingOrder(batchPresets + discovered.filter { !isRealtimeModelID($0) })
    }

    /// Custom IDs always win over picker presets so a future model works with no code change.
    public static func resolvedModelID(custom: String, selected: String, fallback: String) -> String {
        let trimmedCustom = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedCustom.isEmpty { return trimmedCustom }
        let trimmedSelected = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSelected.isEmpty { return trimmedSelected }
        return fallback
    }

    public static func uniquePreservingOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.compactMap { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { return nil }
            return trimmed
        }
    }
}

public struct ElevenLabsDiscoveredModel: Codable, Hashable, Sendable, Identifiable {
    public var modelID: String
    public var name: String?
    public var description: String?
    public var canDoTextToSpeech: Bool?
    public var canDoSpeechToText: Bool?

    public var id: String { modelID }

    public init(
        modelID: String,
        name: String? = nil,
        description: String? = nil,
        canDoTextToSpeech: Bool? = nil,
        canDoSpeechToText: Bool? = nil
    ) {
        self.modelID = modelID
        self.name = name
        self.description = description
        self.canDoTextToSpeech = canDoTextToSpeech
        self.canDoSpeechToText = canDoSpeechToText
    }

    enum CodingKeys: String, CodingKey {
        case modelID = "model_id"
        case name
        case description
        case canDoTextToSpeech = "can_do_text_to_speech"
        case canDoSpeechToText = "can_do_speech_to_text"
    }
}

public struct ElevenLabsSettings: Codable, Hashable, Sendable {
    public var region: ElevenLabsRegion
    public var keyboardMode: ElevenLabsKeyboardMode
    public var realtimeModelID: String
    public var batchModelID: String
    public var customRealtimeModelID: String
    public var customBatchModelID: String
    public var discoveredModelIDs: [String]
    public var removeFillerWords: Bool
    public var usePersonalDictionaryAsKeyterms: Bool
    public var speakerDiarizationInNotetaker: Bool

    public init(
        region: ElevenLabsRegion = .global,
        keyboardMode: ElevenLabsKeyboardMode = .realtime,
        realtimeModelID: String = ElevenLabsModelCatalog.defaultRealtimeModel,
        batchModelID: String = ElevenLabsModelCatalog.defaultBatchModel,
        customRealtimeModelID: String = "",
        customBatchModelID: String = "",
        discoveredModelIDs: [String] = [],
        removeFillerWords: Bool = true,
        usePersonalDictionaryAsKeyterms: Bool = false,
        speakerDiarizationInNotetaker: Bool = true
    ) {
        self.region = region
        self.keyboardMode = keyboardMode
        self.realtimeModelID = realtimeModelID
        self.batchModelID = batchModelID
        self.customRealtimeModelID = customRealtimeModelID
        self.customBatchModelID = customBatchModelID
        self.discoveredModelIDs = discoveredModelIDs
        self.removeFillerWords = removeFillerWords
        self.usePersonalDictionaryAsKeyterms = usePersonalDictionaryAsKeyterms
        self.speakerDiarizationInNotetaker = speakerDiarizationInNotetaker
    }

    public static let `default` = ElevenLabsSettings()

    public var resolvedRealtimeModelID: String {
        ElevenLabsModelCatalog.resolvedModelID(
            custom: customRealtimeModelID,
            selected: realtimeModelID,
            fallback: ElevenLabsModelCatalog.defaultRealtimeModel
        )
    }

    public var resolvedBatchModelID: String {
        ElevenLabsModelCatalog.resolvedModelID(
            custom: customBatchModelID,
            selected: batchModelID,
            fallback: ElevenLabsModelCatalog.defaultBatchModel
        )
    }

    public var realtimePickerChoices: [String] {
        ElevenLabsModelCatalog.realtimeChoices(discovered: discoveredModelIDs)
    }

    public var batchPickerChoices: [String] {
        ElevenLabsModelCatalog.batchChoices(discovered: discoveredModelIDs)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        region = try container.decodeIfPresent(ElevenLabsRegion.self, forKey: .region) ?? .global
        keyboardMode = try container.decodeIfPresent(ElevenLabsKeyboardMode.self, forKey: .keyboardMode) ?? .realtime
        realtimeModelID = try container.decodeIfPresent(String.self, forKey: .realtimeModelID) ?? ElevenLabsModelCatalog.defaultRealtimeModel
        batchModelID = try container.decodeIfPresent(String.self, forKey: .batchModelID) ?? ElevenLabsModelCatalog.defaultBatchModel
        customRealtimeModelID = try container.decodeIfPresent(String.self, forKey: .customRealtimeModelID) ?? ""
        customBatchModelID = try container.decodeIfPresent(String.self, forKey: .customBatchModelID) ?? ""
        discoveredModelIDs = try container.decodeIfPresent([String].self, forKey: .discoveredModelIDs) ?? []
        removeFillerWords = try container.decodeIfPresent(Bool.self, forKey: .removeFillerWords) ?? true
        usePersonalDictionaryAsKeyterms = try container.decodeIfPresent(Bool.self, forKey: .usePersonalDictionaryAsKeyterms) ?? false
        speakerDiarizationInNotetaker = try container.decodeIfPresent(Bool.self, forKey: .speakerDiarizationInNotetaker) ?? true
    }
}

public struct SpeechEngineResolution: Equatable, Sendable {
    public var preference: SpeechEnginePreference
    public var useElevenLabs: Bool
    public var fallbackNote: String?
    public var modelID: String
    public var keyboardMode: ElevenLabsKeyboardMode
    public var localName: String

    public init(
        preference: SpeechEnginePreference,
        useElevenLabs: Bool,
        fallbackNote: String?,
        modelID: String,
        keyboardMode: ElevenLabsKeyboardMode,
        localName: String = "On-device Apple Speech"
    ) {
        self.localName = localName
        self.preference = preference
        self.useElevenLabs = useElevenLabs
        self.fallbackNote = fallbackNote
        self.modelID = modelID
        self.keyboardMode = keyboardMode
    }

    public var summaryLabel: String {
        if useElevenLabs {
            return "ElevenLabs · \(modelID)"
        }
        return localName
    }
}

public enum SpeechEngineResolver {
    public static func resolve(
        settings: FlowVoiceSettings,
        apiKey: String?,
        isOnline: Bool,
        forKeyboard: Bool
    ) -> SpeechEngineResolution {
        let elevenLabs = settings.elevenLabs
        let localName = settings.usesOfflineModel(forKeyboard: forKeyboard) ? "On-device Nemotron" : "On-device Apple Speech"
        let modelID = forKeyboard && elevenLabs.keyboardMode == .realtime
            ? elevenLabs.resolvedRealtimeModelID
            : elevenLabs.resolvedBatchModelID
        if settings.privacyMode || settings.hybridMode == .onDeviceOnly || settings.speechEngine == .onDevice {
            return SpeechEngineResolution(
                preference: settings.speechEngine,
                useElevenLabs: false,
                fallbackNote: settings.privacyMode && settings.speechEngine == .elevenLabs
                    ? "Privacy Mode keeps transcription on device."
                    : nil,
                modelID: modelID,
                keyboardMode: elevenLabs.keyboardMode,
                localName: localName
            )
        }
        let key = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if key.isEmpty {
            return SpeechEngineResolution(
                preference: .elevenLabs,
                useElevenLabs: false,
                fallbackNote: "ElevenLabs API key is missing, so FlowVoice used on-device speech.",
                modelID: modelID,
                keyboardMode: elevenLabs.keyboardMode,
                localName: localName
            )
        }
        if !isOnline {
            return SpeechEngineResolution(
                preference: .elevenLabs,
                useElevenLabs: false,
                fallbackNote: "You're offline, so FlowVoice used on-device speech.",
                modelID: modelID,
                keyboardMode: elevenLabs.keyboardMode,
                localName: localName
            )
        }
        return SpeechEngineResolution(
            preference: .elevenLabs,
            useElevenLabs: true,
            fallbackNote: nil,
            modelID: modelID,
            keyboardMode: elevenLabs.keyboardMode,
                localName: localName
        )
    }
}

public enum KeyboardSpeechOutcome {
    public static let lastProviderKey = "keyboard.lastSuccessfulSpeechProvider"

    public static func isEmpty(_ error: Error) -> Bool {
        if case FlowVoiceAIError.emptyTranscript = error { return true }
        let ns = error as NSError
        return (ns.domain == "kAFAssistantErrorDomain" && ns.code == 1110)
            || ["no speech detected", "no speech was captured", "no speech recognised", "no speech recognized"]
                .contains(ns.localizedDescription.lowercased().trimmingCharacters(in: .punctuationCharacters))
    }

    // Only reject near-zero PCM (16-bit little-endian). Leave quiet speech to recognition.
    public static func nearSilent(_ pcm: Data) -> Bool {
        pcm.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Bool in
            for offset in stride(from: 0, to: bytes.count - 1, by: 2) {
                let sample = Int16(bitPattern: UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8))
                if abs(Int(sample)) > 32 { return false }
            }
            return true
        }
    }
}

public enum ScribeAccountError: LocalizedError {
    case rejected, restricted
    public var errorDescription: String? {
        switch self {
        case .rejected: return "ElevenLabs rejected the key for this workspace. Check API region and key."
        case .restricted: return "This key cannot read account information. Check key permissions. Speech access may differ."
        }
    }
}
