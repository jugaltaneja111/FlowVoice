import Foundation

public enum AppGroupConstants {
    public static let suiteName = "group.com.jugaltaneja.flowvoice"
    public static let urlScheme = "flowvoice"
    public static let dictateURL = URL(string: "flowvoice://dictate")!
    public static let heartbeatTimeout: TimeInterval = 8

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: suiteName) ?? .standard
    }

    public static var containerURL: URL? {
        #if canImport(Darwin)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suiteName)
        #else
        nil
        #endif
    }
}

public enum DarwinNotificationName {
    public static let command = "com.jugaltaneja.flowvoice.dictation.command"
    public static let state = "com.jugaltaneja.flowvoice.dictation.state"
    public static let result = "com.jugaltaneja.flowvoice.dictation.result"
    public static let heartbeat = "com.jugaltaneja.flowvoice.container.heartbeat"
}

public enum DictationPhase: String, Codable, Sendable, CaseIterable {
    case idle
    case launching
    case ready
    case recording
    case processing
    case completed
    case failed
    case cancelled
}

public enum DictationCommandKind: String, Codable, Sendable {
    case start
    case stop
    case cancel
    case undo
    case ping
}

public struct DictationCommand: Codable, Hashable, Sendable {
    public var id: UUID
    public var kind: DictationCommandKind
    public var languageCode: String
    public var tone: ToneStyle
    public var context: ContextPreset
    public var quietMode: Bool
    public var issuedAt: Date

    public init(
        id: UUID = UUID(),
        kind: DictationCommandKind,
        languageCode: String = LanguageCatalog.defaultLanguageCode,
        tone: ToneStyle = .casual,
        context: ContextPreset = .none,
        quietMode: Bool = false,
        issuedAt: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.languageCode = languageCode
        self.tone = tone
        self.context = context
        self.quietMode = quietMode
        self.issuedAt = issuedAt
    }
}

public struct DictationSessionSnapshot: Codable, Hashable, Sendable {
    public var sessionID: UUID
    public var phase: DictationPhase
    public var partialText: String
    public var finalText: String
    public var errorMessage: String?
    public var audioSessionActive: Bool
    public var lastHeartbeat: Date?
    public var languageCode: String
    public var tone: ToneStyle
    public var quietMode: Bool
    public var engine: AIEngineKind?
    public var updatedAt: Date

    public init(
        sessionID: UUID = UUID(),
        phase: DictationPhase = .idle,
        partialText: String = "",
        finalText: String = "",
        errorMessage: String? = nil,
        audioSessionActive: Bool = false,
        lastHeartbeat: Date? = nil,
        languageCode: String = LanguageCatalog.defaultLanguageCode,
        tone: ToneStyle = .casual,
        quietMode: Bool = false,
        engine: AIEngineKind? = nil,
        updatedAt: Date = Date()
    ) {
        self.sessionID = sessionID
        self.phase = phase
        self.partialText = partialText
        self.finalText = finalText
        self.errorMessage = errorMessage
        self.audioSessionActive = audioSessionActive
        self.lastHeartbeat = lastHeartbeat
        self.languageCode = languageCode
        self.tone = tone
        self.quietMode = quietMode
        self.engine = engine
        self.updatedAt = updatedAt
    }

    public var isContainerReady: Bool {
        guard audioSessionActive, let lastHeartbeat else { return false }
        return Date().timeIntervalSince(lastHeartbeat) <= AppGroupConstants.heartbeatTimeout
    }
}

public enum DictationIPCCodec {
    public static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    public static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    public static func encode<T: Encodable>(_ value: T) throws -> Data {
        try encoder.encode(value)
    }

    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        try decoder.decode(type, from: data)
    }

    public static func encodeToString<T: Encodable>(_ value: T) throws -> String {
        let data = try encode(value)
        guard let string = String(data: data, encoding: .utf8) else {
            throw FlowVoiceAIError.decodingFailed("UTF-8 conversion failed")
        }
        return string
    }

    public static func decodeFromString<T: Decodable>(_ type: T.Type, from string: String) throws -> T {
        guard let data = string.data(using: .utf8) else {
            throw FlowVoiceAIError.decodingFailed("Invalid UTF-8 payload")
        }
        return try decode(type, from: data)
    }
}

public final class AppGroupStore: @unchecked Sendable {
    public enum Key {
        public static let snapshot = "ipc.dictation.snapshot"
        public static let command = "ipc.dictation.command"
        public static let lastInsertedText = "ipc.dictation.lastInsertedText"
        public static let keyboardInstalledHint = "ipc.keyboard.seen"
    }

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let lock = NSLock()

    public init(defaults: UserDefaults = AppGroupConstants.sharedDefaults, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
    }

    public func loadSnapshot() -> DictationSessionSnapshot {
        lock.lock()
        defer { lock.unlock() }
        if let data = defaults.data(forKey: Key.snapshot),
           let snapshot = try? DictationIPCCodec.decode(DictationSessionSnapshot.self, from: data) {
            return snapshot
        }
        if let url = snapshotFileURL(),
           let data = try? Data(contentsOf: url),
           let snapshot = try? DictationIPCCodec.decode(DictationSessionSnapshot.self, from: data) {
            return snapshot
        }
        return DictationSessionSnapshot()
    }

    public func saveSnapshot(_ snapshot: DictationSessionSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? DictationIPCCodec.encode(snapshot) else { return }
        defaults.set(data, forKey: Key.snapshot)
        if let url = snapshotFileURL() {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func loadCommand() -> DictationCommand? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: Key.command) else { return nil }
        return try? DictationIPCCodec.decode(DictationCommand.self, from: data)
    }

    public func saveCommand(_ command: DictationCommand) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? DictationIPCCodec.encode(command) {
            defaults.set(data, forKey: Key.command)
        }
    }

    public func saveLastInsertedText(_ text: String) {
        defaults.set(text, forKey: Key.lastInsertedText)
    }

    public func loadLastInsertedText() -> String {
        defaults.string(forKey: Key.lastInsertedText) ?? ""
    }

    public func markKeyboardSeen() {
        defaults.set(true, forKey: Key.keyboardInstalledHint)
    }

    public func keyboardHasBeenSeen() -> Bool {
        defaults.bool(forKey: Key.keyboardInstalledHint)
    }

    private func snapshotFileURL() -> URL? {
        AppGroupConstants.containerURL?.appendingPathComponent("dictation-snapshot.json")
    }
}

public enum DarwinNotifier {
    public static func post(_ name: String) {
        #if canImport(Darwin)
        let cfName = CFNotificationName(name as CFString)
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            cfName,
            nil,
            nil,
            true
        )
        #else
        NotificationCenter.default.post(name: Notification.Name(name), object: nil)
        #endif
    }
}

#if canImport(Darwin)
import Darwin

public final class DarwinNotificationObserver {
    private let name: String
    private let handler: () -> Void

    public init(name: String, handler: @escaping () -> Void) {
        self.name = name
        self.handler = handler
        let callback: CFNotificationCallback = { _, observer, _, _, _ in
            guard let observer else { return }
            let instance = Unmanaged<DarwinNotificationObserver>.fromOpaque(observer).takeUnretainedValue()
            instance.handler()
        }
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            callback,
            name as CFString,
            nil,
            .deliverImmediately
        )
    }

    deinit {
        CFNotificationCenterRemoveObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            Unmanaged.passUnretained(self).toOpaque(),
            CFNotificationName(name as CFString),
            nil
        )
    }
}
#else
public final class DarwinNotificationObserver {
    private var token: NSObjectProtocol?

    public init(name: String, handler: @escaping () -> Void) {
        token = NotificationCenter.default.addObserver(
            forName: Notification.Name(name),
            object: nil,
            queue: nil
        ) { _ in
            handler()
        }
    }

    deinit {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
#endif
