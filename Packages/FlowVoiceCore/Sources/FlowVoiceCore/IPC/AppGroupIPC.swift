import Foundation

public enum AppGroupConstants {
    public static let suiteName = SharedContainer.preferredGroupID
    public static let urlScheme = "flowvoice"
    public static let dictateURL = URL(string: "flowvoice://dictate")!
    public static let settingsURL = URL(string: "flowvoice://settings")!
    public static let heartbeatTimeout: TimeInterval = 8
    public static let launchTimeout: TimeInterval = 4

    /// Candidate App Group IDs from the signed provisioning profile, AltStore
    /// `ALTAppGroups`, then the built-in FlowVoice group. Profile IDs are sorted
    /// so the app and keyboard always pick the same Flarestore group.
    public static func candidateSuiteNames(bundle: Bundle = .main) -> [String] {
        SharedContainer.candidateGroupIDs(bundle: bundle)
    }

    public static var resolution: AppGroupResolution {
        SharedContainer.resolution()
    }

    public static var resolvedSuiteName: String {
        resolution.resolvedID
    }

    public static var isAppGroupAvailable: Bool {
        resolution.isAvailable
    }

    public static var sharedDefaults: UserDefaults {
        UserDefaults(suiteName: resolvedSuiteName) ?? .standard
    }

    public static var containerURL: URL? {
        containerURL(for: resolvedSuiteName)
    }

    public static func containerURL(for suite: String) -> URL? {
        #if canImport(Darwin)
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: suite)
        #else
        nil
        #endif
    }
}

public struct KeyboardLaunchDiagnostics: Equatable, Sendable {
    public var hasFullAccess: Bool
    public var appGroupAvailable: Bool
    public var urlOpenAttempted: Bool
    public var urlOpenSucceeded: Bool?

    public init(
        hasFullAccess: Bool,
        appGroupAvailable: Bool,
        urlOpenAttempted: Bool = false,
        urlOpenSucceeded: Bool? = nil
    ) {
        self.hasFullAccess = hasFullAccess
        self.appGroupAvailable = appGroupAvailable
        self.urlOpenAttempted = urlOpenAttempted
        self.urlOpenSucceeded = urlOpenSucceeded
    }

    public var timeoutMessage: String {
        if !hasFullAccess {
            return "Allow Full Access for the FlowVoice keyboard in Settings → General → Keyboard → Keyboards → FlowVoice, then tap Retry."
        }
        if !appGroupAvailable {
            return "The shared App Group is unavailable. Reinstall FlowVoice with the keyboard extension kept, then tap Retry. Sideloaders must not strip PlugIns or rewrite only one App Group."
        }
        if urlOpenAttempted, urlOpenSucceeded == false {
            return "iOS blocked opening FlowVoice. Tap Open FlowVoice, allow the microphone, then return here and tap Retry."
        }
        return "FlowVoice did not start background audio. Tap Open FlowVoice, allow the microphone, then return and tap Retry."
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
    /// The words say how to change selected text, so they are not cleaned up or kept in history.
    public var isInstruction: Bool?

    /// Old commands must not start the microphone when the app is opened later.
    public var isFresh: Bool { abs(Date().timeIntervalSince(issuedAt)) < 60 }

    public init(
        id: UUID = UUID(),
        kind: DictationCommandKind,
        languageCode: String = LanguageCatalog.defaultLanguageCode,
        tone: ToneStyle = .casual,
        context: ContextPreset = .none,
        quietMode: Bool = false,
        issuedAt: Date = Date(),
        isInstruction: Bool? = nil
    ) {
        self.isInstruction = isInstruction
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
    public var audioLevel: Float
    public var inputRouteName: String
    public var updatedAt: Date
    /// Whether the app is writing a recording, by its latest report. Nil when it has not said.
    public var isContainerCapturing: Bool?

    private enum CodingKeys: String, CodingKey {
        case sessionID, phase, partialText, finalText, errorMessage
        case audioSessionActive, lastHeartbeat, languageCode, tone, quietMode
        case engine, audioLevel, inputRouteName, updatedAt
    }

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
        audioLevel: Float = 0,
        inputRouteName: String = "iPhone Microphone",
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
        self.audioLevel = audioLevel
        self.inputRouteName = inputRouteName
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessionID = try container.decodeIfPresent(UUID.self, forKey: .sessionID) ?? UUID()
        phase = try container.decodeIfPresent(DictationPhase.self, forKey: .phase) ?? .idle
        partialText = try container.decodeIfPresent(String.self, forKey: .partialText) ?? ""
        finalText = try container.decodeIfPresent(String.self, forKey: .finalText) ?? ""
        errorMessage = try container.decodeIfPresent(String.self, forKey: .errorMessage)
        audioSessionActive = try container.decodeIfPresent(Bool.self, forKey: .audioSessionActive) ?? false
        lastHeartbeat = try container.decodeIfPresent(Date.self, forKey: .lastHeartbeat)
        languageCode = try container.decodeIfPresent(String.self, forKey: .languageCode) ?? LanguageCatalog.defaultLanguageCode
        tone = try container.decodeIfPresent(ToneStyle.self, forKey: .tone) ?? .casual
        quietMode = try container.decodeIfPresent(Bool.self, forKey: .quietMode) ?? false
        engine = try container.decodeIfPresent(AIEngineKind.self, forKey: .engine)
        audioLevel = try container.decodeIfPresent(Float.self, forKey: .audioLevel) ?? 0
        inputRouteName = try container.decodeIfPresent(String.self, forKey: .inputRouteName) ?? "iPhone Microphone"
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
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
        public static let lastInsertedSession = "ipc.dictation.lastInsertedSession"
        public static let typed = "ipc.dictation.typed"
        public static let keyboardInstalledHint = "ipc.keyboard.seen"
        public static let audioLevel = "ipc.dictation.audioLevel"
        public static let inputRouteName = "ipc.dictation.inputRouteName"
        public static let appGroupProbe = "ipc.appGroup.probe"
        public static let personalization = "ipc.personalization.cache"
        public static let pendingKeyboardAudio = "ipc.keyboard.pendingAudio"
        public static let openRecording = "ipc.keyboard.openRecording"
        public static let heartbeat = "ipc.container.heartbeat"
        public static let keyboardFullAccess = "ipc.keyboard.fullAccess"
    }

    private let defaults: UserDefaults
    private let fileManager: FileManager
    private let lock = NSLock()
    private var lastMeter: (level: Float, routeName: String)?

    public init(defaults: UserDefaults = AppGroupConstants.sharedDefaults, fileManager: FileManager = .default) {
        self.defaults = defaults
        self.fileManager = fileManager
    }

    /// The app reports here that it is ready to record. This is apart from the snapshot, so that
    /// reporting every two seconds never undoes what the keyboard has just written there.
    public func saveHeartbeat(active: Bool, capturing: Bool = false, now: Date = Date()) {
        defaults.set(["active": active, "capturing": capturing, "at": now.timeIntervalSince1970] as [String: Any], forKey: Key.heartbeat)
        defaults.synchronize()
    }

    public func saveOpenRecording(_ recording: OpenRecording?) {
        if let recording, let data = try? DictationIPCCodec.encode(recording) { defaults.set(data, forKey: Key.openRecording) }
        else { defaults.removeObject(forKey: Key.openRecording) }
        defaults.synchronize()
    }

    public func loadOpenRecording() -> OpenRecording? {
        guard let data = defaults.data(forKey: Key.openRecording),
              let recording = try? DictationIPCCodec.decode(OpenRecording.self, from: data),
              RecordingFile.isRecordingName(recording.fileName) else { return nil }
        return recording
    }

    public func loadSnapshot() -> DictationSessionSnapshot {
        var snapshot = storedSnapshot()
        if let beat = defaults.dictionary(forKey: Key.heartbeat), let active = beat["active"] as? Bool, let at = beat["at"] as? Double {
            snapshot.audioSessionActive = active
            snapshot.lastHeartbeat = Date(timeIntervalSince1970: at)
            snapshot.isContainerCapturing = beat["capturing"] as? Bool
        }
        return snapshot
    }

    private func storedSnapshot() -> DictationSessionSnapshot {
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

    public func publishMeter(level: Float, routeName: String) {
        lock.lock()
        defer { lock.unlock() }
        // Called twelve times a second, so write once, and only when something changed.
        if let last = lastMeter, last.level == level, last.routeName == routeName { return }
        if let url = meterFileURL(),
           let data = try? DictationIPCCodec.encode(MeterPayload(level: level, routeName: routeName, updatedAt: Date())),
           (try? data.write(to: url, options: .atomic)) != nil {
            lastMeter = (level, routeName)
            return
        }
        defaults.set(Double(level), forKey: Key.audioLevel)
        defaults.set(routeName, forKey: Key.inputRouteName)
        lastMeter = (level, routeName)
    }

    public func loadMeter() -> (level: Float, routeName: String) {
        lock.lock()
        defer { lock.unlock() }
        if let url = meterFileURL(),
           let data = try? Data(contentsOf: url),
           let payload = try? DictationIPCCodec.decode(MeterPayload.self, from: data) {
            return (payload.level, payload.routeName)
        }
        let stored = defaults.object(forKey: Key.audioLevel)
        let level: Float
        if let value = stored as? Float {
            level = value
        } else if let value = stored as? Double {
            level = Float(value)
        } else if let value = stored as? NSNumber {
            level = value.floatValue
        } else {
            level = 0
        }
        let route = defaults.string(forKey: Key.inputRouteName) ?? "iPhone Microphone"
        return (level, route)
    }

    public func saveSnapshot(_ snapshot: DictationSessionSnapshot) {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? DictationIPCCodec.encode(snapshot) else { return }
        defaults.set(data, forKey: Key.snapshot)
        defaults.synchronize()
        if let url = snapshotFileURL() {
            try? data.write(to: url, options: .atomic)
        }
    }

    public func loadCommand() -> DictationCommand? {
        lock.lock()
        defer { lock.unlock() }
        if let data = defaults.data(forKey: Key.command),
           let command = try? DictationIPCCodec.decode(DictationCommand.self, from: data) {
            return command
        }
        if let url = commandFileURL(),
           let data = try? Data(contentsOf: url),
           let command = try? DictationIPCCodec.decode(DictationCommand.self, from: data) {
            return command
        }
        return nil
    }

    public func saveCommand(_ command: DictationCommand) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? DictationIPCCodec.encode(command) {
            defaults.set(data, forKey: Key.command)
            defaults.synchronize()
            if let url = commandFileURL() {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public func saveLastInsertedText(_ text: String) {
        defaults.set(text, forKey: Key.lastInsertedText)
    }

    public func loadLastInsertedText() -> String {
        defaults.string(forKey: Key.lastInsertedText) ?? ""
    }

    /// Kept only for taking the dictation out again, and only while history is on.
    public func saveTyped(_ typed: ScratchThat.Typed?) {
        if let typed, KeyboardHistoryInbox.enabled, let data = try? JSONEncoder().encode(typed) { defaults.set(data, forKey: Key.typed) }
        else { defaults.removeObject(forKey: Key.typed) }
    }

    public func loadTyped() -> ScratchThat.Typed? {
        defaults.data(forKey: Key.typed).flatMap { try? JSONDecoder().decode(ScratchThat.Typed.self, from: $0) }
    }

    public func saveLastInsertedSession(_ sessionID: UUID) {
        defaults.set(sessionID.uuidString, forKey: Key.lastInsertedSession)
        defaults.synchronize()
    }

    public func loadLastInsertedSession() -> UUID? {
        guard let raw = defaults.string(forKey: Key.lastInsertedSession) else { return nil }
        return UUID(uuidString: raw)
    }

    public func markKeyboardSeen() {
        defaults.set(true, forKey: Key.keyboardInstalledHint)
    }

    public func keyboardHasBeenSeen() -> Bool {
        defaults.bool(forKey: Key.keyboardInstalledHint)
    }

    public func publishAppGroupProbe(_ value: String = UUID().uuidString) {
        defaults.set(value, forKey: Key.appGroupProbe)
        defaults.synchronize()
        if let url = AppGroupConstants.containerURL?.appendingPathComponent("app-group-probe.txt") {
            try? value.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    public func loadAppGroupProbe() -> String? {
        if let value = defaults.string(forKey: Key.appGroupProbe), !value.isEmpty {
            return value
        }
        if let url = AppGroupConstants.containerURL?.appendingPathComponent("app-group-probe.txt"),
           let value = try? String(contentsOf: url, encoding: .utf8),
           !value.isEmpty {
            return value
        }
        return nil
    }

    public func saveKeyboardFullAccess(_ enabled: Bool) {
        defaults.set(enabled, forKey: Key.keyboardFullAccess)
    }

    public func keyboardHasFullAccess() -> Bool {
        defaults.bool(forKey: Key.keyboardFullAccess)
    }

    public func savePersonalization(dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO]) {
        let cache = PersonalizationCache(dictionary: dictionary, snippets: snippets)
        if let data = try? DictationIPCCodec.encode(cache) {
            defaults.set(data, forKey: Key.personalization)
            if let url = AppGroupConstants.containerURL?.appendingPathComponent("personalization.json") {
                try? data.write(to: url, options: .atomic)
            }
        }
    }

    public func loadPersonalization() -> (dictionary: [DictionaryEntryDTO], snippets: [VoiceSnippetDTO]) {
        if let data = defaults.data(forKey: Key.personalization),
           let cache = try? DictationIPCCodec.decode(PersonalizationCache.self, from: data) {
            return (cache.dictionary, cache.snippets)
        }
        if let url = AppGroupConstants.containerURL?.appendingPathComponent("personalization.json"),
           let data = try? Data(contentsOf: url),
           let cache = try? DictationIPCCodec.decode(PersonalizationCache.self, from: data) {
            return (cache.dictionary, cache.snippets)
        }
        return ([], [])
    }

    public func savePendingKeyboardAudio(fileName: String) {
        defaults.set(fileName, forKey: Key.pendingKeyboardAudio)
        defaults.synchronize()
    }

    public func loadPendingKeyboardAudio() -> String? {
        defaults.string(forKey: Key.pendingKeyboardAudio)
    }

    public func clearPendingKeyboardAudio() {
        defaults.removeObject(forKey: Key.pendingKeyboardAudio)
    }

    private func snapshotFileURL() -> URL? {
        AppGroupConstants.containerURL?.appendingPathComponent("dictation-snapshot.json")
    }

    private func commandFileURL() -> URL? {
        AppGroupConstants.containerURL?.appendingPathComponent("dictation-command.json")
    }

    private func meterFileURL() -> URL? {
        AppGroupConstants.containerURL?.appendingPathComponent("dictation-meter.json")
    }
}

private struct MeterPayload: Codable {
    var level: Float
    var routeName: String
    var updatedAt: Date
}

private struct PersonalizationCache: Codable {
    var dictionary: [DictionaryEntryDTO]
    var snippets: [VoiceSnippetDTO]
}

/// Shared keyboard ↔ container transitions so both processes agree on the handoff lifecycle.
public enum DictationFlow {
    public struct KeyboardMicResult: Equatable, Sendable {
        public var snapshot: DictationSessionSnapshot
        public var command: DictationCommand?
        public var shouldOpenContainerApp: Bool

        public init(snapshot: DictationSessionSnapshot, command: DictationCommand?, shouldOpenContainerApp: Bool) {
            self.snapshot = snapshot
            self.command = command
            self.shouldOpenContainerApp = shouldOpenContainerApp
        }
    }

    public static func keyboardMicTapped(
        snapshot: DictationSessionSnapshot,
        languageCode: String,
        tone: ToneStyle,
        context: ContextPreset,
        quietMode: Bool
    ) -> KeyboardMicResult {
        if snapshot.phase == .recording {
            let command = DictationCommand(
                kind: .stop,
                languageCode: languageCode,
                tone: tone,
                context: context,
                quietMode: quietMode
            )
            var next = snapshot
            next.phase = .processing
            next.partialText = "Cleaning up..."
            next.updatedAt = Date()
            return KeyboardMicResult(snapshot: next, command: command, shouldOpenContainerApp: false)
        }

        let command = DictationCommand(
            kind: .start,
            languageCode: languageCode,
            tone: tone,
            context: context,
            quietMode: quietMode
        )
        var next = snapshot
        next.languageCode = languageCode
        next.tone = tone
        next.quietMode = quietMode
        next.errorMessage = nil
        next.updatedAt = Date()
        if snapshot.isContainerReady {
            next.phase = .recording
            next.partialText = "Listening"
            return KeyboardMicResult(snapshot: next, command: command, shouldOpenContainerApp: false)
        }
        next.phase = .launching
        next.partialText = "Opening FlowVoice to start background audio..."
        next.updatedAt = Date()
        return KeyboardMicResult(snapshot: next, command: command, shouldOpenContainerApp: true)
    }

    /// The process that was recording or transcribing has gone.
    public static func isAbandoned(_ snapshot: DictationSessionSnapshot, now: Date = Date()) -> Bool {
        switch snapshot.phase {
        case .recording:
            guard snapshot.isContainerReady, let heard = snapshot.lastHeartbeat else { return true }
            // The app has the microphone, but is not recording although it has had time to begin.
            return snapshot.isContainerCapturing == false && heard.timeIntervalSince(snapshot.updatedAt) > 3
        // The app also transcribes without a microphone session, so give it time.
        case .processing: return !snapshot.isContainerReady && now.timeIntervalSince(snapshot.updatedAt) > 120
        default: return false
        }
    }

    public static func shouldTimeoutLaunch(
        snapshot: DictationSessionSnapshot,
        now: Date = Date(),
        timeout: TimeInterval = AppGroupConstants.launchTimeout
    ) -> Bool {
        guard snapshot.phase == .launching, !snapshot.isContainerReady else { return false }
        return now.timeIntervalSince(snapshot.updatedAt) > timeout
    }

    /// The app has the microphone but did not start the recording that was asked for. It normally does so at once, and
    /// a second request then would put the previous dictation's identity back, so that this one counts as typed already.
    public static func shouldStartAgain(_ snapshot: DictationSessionSnapshot, now: Date = Date()) -> Bool {
        snapshot.phase == .ready && snapshot.isContainerReady && now.timeIntervalSince(snapshot.updatedAt) > 2
    }

    public static func cancel(snapshot: DictationSessionSnapshot) -> (DictationSessionSnapshot, DictationCommand) {
        var next = snapshot
        next.phase = .cancelled
        next.partialText = ""
        next.finalText = ""
        next.audioLevel = 0
        next.errorMessage = nil
        next.updatedAt = Date()
        let command = DictationCommand(kind: .cancel, languageCode: snapshot.languageCode, tone: snapshot.tone, quietMode: snapshot.quietMode)
        return (next, command)
    }

    public static func finish(snapshot: DictationSessionSnapshot) -> (DictationSessionSnapshot, DictationCommand) {
        var next = snapshot
        next.phase = .processing
        next.partialText = "Cleaning up..."
        next.updatedAt = Date()
        let command = DictationCommand(kind: .stop, languageCode: snapshot.languageCode, tone: snapshot.tone, quietMode: snapshot.quietMode)
        return (next, command)
    }

    public static func containerReady(snapshot: DictationSessionSnapshot, routeName: String) -> DictationSessionSnapshot {
        var next = snapshot
        next.phase = snapshot.phase == .launching || snapshot.phase == .idle || snapshot.phase == .cancelled ? .ready : snapshot.phase
        next.audioSessionActive = true
        next.lastHeartbeat = Date()
        next.inputRouteName = routeName
        next.errorMessage = nil
        next.updatedAt = Date()
        return next
    }

    /// FlowVoice was opened by the keyboard's microphone button and has the microphone now. When it took long to open,
    /// the keyboard may have given up and begun to record by itself. iOS stops that as soon as the app is in front, so
    /// the app still starts the recording that was asked for. Otherwise the keyboard says "Listening" and nobody records.
    public static func appOpened(snapshot: DictationSessionSnapshot, command: DictationCommand?, done: UUID?, routeName: String) -> DictationSessionSnapshot {
        var next = containerReady(snapshot: snapshot, routeName: routeName)
        if next.phase == .recording, let command, command.kind == .start, command.isFresh, command.id != done { next.phase = .ready }
        return next
    }

    public static func recording(snapshot: DictationSessionSnapshot, routeName: String, level: Float) -> DictationSessionSnapshot {
        var next = snapshot
        next.phase = .recording
        next.partialText = "Listening"
        next.inputRouteName = routeName
        next.audioLevel = level
        next.audioSessionActive = true
        next.lastHeartbeat = Date()
        next.errorMessage = nil
        next.updatedAt = Date()
        return next
    }

    public static func launchTimedOut(
        snapshot: DictationSessionSnapshot,
        diagnostics: KeyboardLaunchDiagnostics = KeyboardLaunchDiagnostics(hasFullAccess: true, appGroupAvailable: true)
    ) -> DictationSessionSnapshot {
        var next = snapshot
        next.phase = .failed
        next.errorMessage = diagnostics.timeoutMessage
        next.updatedAt = Date()
        return next
    }
}

/// Notices when the keyboard did not survive asking iOS to open the app. The keyboard then records by
/// itself, until the app does open or a new build is installed.
public enum AppOpening {
    private static let key = "keyboard.openingApp"
    private static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0" }

    public static func begin(defaults: UserDefaults = AppGroupConstants.sharedDefaults, build: String? = nil) {
        defaults.set(build ?? self.build, forKey: key)
    }

    /// The app opened, or the keyboard is still there.
    public static func end(defaults: UserDefaults = AppGroupConstants.sharedDefaults) {
        defaults.removeObject(forKey: key)
    }

    public static var endedKeyboard: Bool { endedKeyboard() }
    public static func endedKeyboard(defaults: UserDefaults = AppGroupConstants.sharedDefaults, build: String? = nil) -> Bool {
        defaults.string(forKey: key) == (build ?? self.build)
    }
}

/// Which app the keyboard is in. The keyboard only knows the number of that app's process, and FlowVoice
/// sometimes learns the app that a number belongs to.
public enum HostProcess {
    private static let current = "keyboard.hostProcess", known = "keyboard.hostApps", started = "keyboard.hostAppsStarted"
    private static let limit = 40

    /// Called by the keyboard before it opens FlowVoice. Nil when iOS did not say, so an old number is never used.
    public static func set(_ process: Int32?, defaults: UserDefaults = AppGroupConstants.sharedDefaults) {
        if let process, process > 0 { defaults.set(Int(process), forKey: current) } else { defaults.removeObject(forKey: current) }
    }

    public static func remember(_ app: String, process: Int32, defaults: UserDefaults = AppGroupConstants.sharedDefaults, start: Double? = nil, now: Date = Date()) {
        guard process > 0, !app.isEmpty, let start = start ?? deviceStart else { return }
        var list = entries(defaults, start: start).filter { $0["app"] as? String != app && $0["process"] as? Int != Int(process) }
        list.append(["app": app, "process": Int(process), "at": now.timeIntervalSince1970])
        defaults.set(Array(list.suffix(limit)), forKey: known)
        defaults.set(start, forKey: started)
    }

    public static var app: String? { app() }
    public static func app(defaults: UserDefaults = AppGroupConstants.sharedDefaults, start: Double? = nil, now: Date = Date()) -> String? {
        guard let process = defaults.object(forKey: current) as? Int, let start = start ?? deviceStart else { return nil }
        return entries(defaults, start: start).last {
            // Within a day the same number is still the same app.
            $0["process"] as? Int == process && now.timeIntervalSince1970 - ($0["at"] as? Double ?? 0) < 86_400
        }?["app"] as? String
    }

    /// iOS gives out the numbers again after a restart.
    private static func entries(_ defaults: UserDefaults, start: Double) -> [[String: Any]] {
        guard let saved = defaults.object(forKey: started) as? Double, abs(saved - start) < 60 else { return [] }
        return defaults.array(forKey: known) as? [[String: Any]] ?? []
    }

    private static var deviceStart: Double? {
        #if canImport(Darwin)
        var time = timeval(), size = MemoryLayout<timeval>.stride
        guard sysctlbyname("kern.boottime", &time, &size, nil, 0) == 0, time.tv_sec > 0 else { return nil }
        return Double(time.tv_sec)
        #else
        return nil
        #endif
    }

    #if canImport(ObjectiveC)
    /// Reads a number that UIKit keeps privately. Nil when this version of iOS has no such method.
    public static func number(of object: NSObject, _ name: String) -> Int32? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector) else { return nil }
        typealias Read = @convention(c) (NSObject, Selector) -> Int32
        let value = unsafeBitCast(object.method(for: selector), to: Read.self)(object, selector)
        return value > 0 ? value : nil
    }
    #endif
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

// One atomic file per session keeps the extension independent of SwiftData.
// Acknowledge only after the main app has committed the record.
public struct KeyboardHistoryInbox {
    public static let disabledKey = "flowvoice.history.disabled"
    public static let failureKey = "flowvoice.history.writeFailed"
    public static var enabled: Bool { !AppGroupConstants.sharedDefaults.bool(forKey: disabledKey) }
    private let directory: URL

    public init(root: URL) {
        directory = root.appendingPathComponent("KeyboardHistory", isDirectory: true)
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent(id.uuidString + ".json")
    }

    public func enqueue(_ item: DictationRecordDTO) throws {
        guard !item.cleanedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let bytes = try JSONEncoder().encode(item)
        #if os(iOS)
        try bytes.write(to: url(item.id), options: [.atomic, .completeFileProtection])
        #else
        try bytes.write(to: url(item.id), options: .atomic)
        #endif
    }

    public func pendingIDs() throws -> [UUID] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        return try fm.contentsOfDirectory(atPath: directory.path).compactMap { file in
            guard file.hasSuffix(".json") else { return nil }
            return UUID(uuidString: String(file.dropLast(5)))
        }
    }

    public func read(_ id: UUID) throws -> DictationRecordDTO {
        let row = try JSONDecoder().decode(DictationRecordDTO.self, from: Data(contentsOf: url(id)))
        guard row.id == id else { throw CocoaError(.fileReadCorruptFile) }
        return row
    }

    public func acknowledge(_ id: UUID) throws {
        try FileManager.default.removeItem(at: url(id))
    }
}
