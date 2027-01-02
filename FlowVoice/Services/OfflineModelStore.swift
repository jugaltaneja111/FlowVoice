import Foundation
import UIKit
import FlowVoiceCore
import OfflineSpeech

/// Uses the downloaded model that is on, and Apple Speech otherwise or if the model fails.
final class DeviceSpeechEngine: OnDeviceSpeechEngine, @unchecked Sendable {
    private let apple = AppleSpeechEngine()

    func transcribe(audioFileURL: URL, languageCode: String, hints: [String], requiresOnDevice: Bool) async throws -> TranscriptionResult {
        if let result = try await OfflineModelStore.transcribe(audioFileURL, languageCode: languageCode, hints: hints) { return result }
        return try await apple.transcribe(audioFileURL: audioFileURL, languageCode: languageCode, hints: hints, requiresOnDevice: requiresOnDevice)
    }
}

/// Downloads, checks and sets up one offline speech model. iOS continues the download in the background.
@MainActor
final class OfflineModelStore: NSObject, ObservableObject {
    enum State: Equatable {
        case absent, downloading(Double), preparing, ready, failed(String)
    }

    static let nemotron = OfflineModelStore(.nemotron, OfflineSpeechModel(), folder: "OfflineModel", session: "flowvoice.offline-model")
    static let tiny = OfflineModelStore(.tiny, TinySpeechModel(), folder: "TinyASR", session: "flowvoice.tinyasr")
    static let all = [nemotron, tiny]

    @Published private(set) var state = State.absent
    /// TinyASR's language files that are here, by name.
    @Published private(set) var present: Set<String> = []
    /// Files that are downloaded while the model is in use, each with how far it is.
    @Published private(set) var adding: [String: Double] = [:]
    @Published private(set) var problem: String?
    nonisolated let model: OfflineModel
    nonisolated private let known: [OfflineModel.File]
    let supported: Bool
    private let speech: any OfflineRecognizer
    private let sessionName: String
    private let defaults = AppGroupConstants.sharedDefaults
    private var idle: Task<Void, Never>?
    private var started = false
    /// The file of `adding` that is being downloaded now.
    private var current: String?
    /// The languages to turn on once their file is here. Kept, because iOS can end the app meanwhile.
    private var wanted: [String] {
        get { defaults.stringArray(forKey: "tinyASR.adding") ?? [] }
        set { defaults.set(newValue, forKey: "tinyASR.adding") }
    }
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: sessionName)
        configuration.sessionSendsLaunchEvents = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    nonisolated private let root: URL
    nonisolated private let folder: URL
    nonisolated private let incoming: URL

    private init(_ model: OfflineModel, _ speech: any OfflineRecognizer, folder name: String, session: String) {
        self.model = model
        known = model.files + (model.engine == .tiny ? TinyLanguages.packs.map(\.file) : [])
        self.speech = speech
        sessionName = session
        supported = ProcessInfo.processInfo.physicalMemory >= model.minimumMemory
        root = URL.applicationSupportDirectory.appendingPathComponent(name, isDirectory: true)
        folder = root.appendingPathComponent(String(model.revision.prefix(8)), isDirectory: true)
        incoming = root.appendingPathComponent("incoming-" + model.revision.prefix(8), isDirectory: true)
        super.init()
    }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { await self?.speech.unload() }
        }
        refresh()
        let installed = keepInstalledLanguages()
        if defaults.bool(forKey: model.loadingKey) {
            // The app closed while the model was loading, most likely for lack of memory. Don't repeat that.
            defaults.set(false, forKey: model.loadingKey)
            use(false)
            state = .failed("FlowVoice closed while loading the model, so it was turned off. Close other apps, then try again.")
        } else if installed, defaults.string(forKey: model.readyKey) == model.revision {
            state = .ready
            resumeAdding()
        } else if installed {
            use(false)
            state = .failed("Setup didn’t finish.")
        } else if FileManager.default.fileExists(atPath: incoming.path) {
            use(false)
            state = .downloading(progress(0))
            session.getAllTasks { tasks in
                if tasks.isEmpty { Task { @MainActor in self.downloadNext() } }
            }
        } else {
            use(false)
        }
    }

    func install() {
        guard supported else { return }
        if model.engine == .tiny { choose(chosen) }
        if OfflineModel.missing(needed, in: folder) == nil { return prepare() }
        let room = max(model.freeSpaceNeeded, needed.reduce(150_000_000) { $0 + $1.bytes })
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free, free < room {
            state = .failed("Free up \(ByteCountFormatter.string(fromByteCount: room, countStyle: .file)) of storage, then try again.")
            return
        }
        do {
            try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        state = .downloading(progress(0))
        downloadNext()
    }

    func remove() {
        use(false)
        defaults.removeObject(forKey: model.readyKey)
        state = .absent
        adding = [:]
        current = nil
        wanted = []
        problem = nil
        session.getAllTasks { $0.forEach { $0.cancel() } }
        Task {
            await speech.unload()
            // Removed again in case a file arrived while the download was being cancelled.
            try? FileManager.default.removeItem(at: root)
            refresh()
        }
    }

    /// Returns nil when Apple Speech should be used.
    static func transcribe(_ recording: URL, languageCode: String, hints: [String]) async throws -> TranscriptionResult? {
        guard let settings = AppModel.current?.settings, settings.offlineModel, settings.offlineEngineReads(languageCode),
              let store = all.first(where: { $0.model.engine == settings.offlineEngine }), store.state == .ready else { return nil }
        // Only one model stays in memory.
        for other in all where other !== store { await other.speech.unload() }
        return try await store.transcribe(recording, languageCode: languageCode, hints: hints)
    }

    private func transcribe(_ recording: URL, languageCode: String, hints: [String]) async throws -> TranscriptionResult? {
        idle?.cancel()
        // Lets a recording finish after the person returns to the app they were typing in.
        let background = BackgroundTime()
        defer {
            background.end()
            idle = Task { [speech] in
                try? await Task.sleep(for: .seconds(180))
                if !Task.isCancelled { await speech.unload() }
            }
        }
        do {
            let languages = chosen.filter(isPresent)
            try await load(languages)
            return try await speech.transcribe(recording, model: folder, languageCode: languageCode, languages: languages, hints: hints)
        } catch {
            if error is CancellationError || KeyboardSpeechOutcome.isEmpty(error) { throw error }
            return nil
        }
    }

    private func load(_ languages: [String]) async throws {
        defaults.set(true, forKey: model.loadingKey)
        defer { defaults.set(false, forKey: model.loadingKey) }
        try await speech.load(from: folder, languages: languages)
    }

    private func prepare() {
        state = .preparing
        Task {
            let background = BackgroundTime()
            defer { background.end() }
            do {
                try await load(chosen)
                guard state == .preparing else { return }
                defaults.set(model.revision, forKey: model.readyKey)
                state = .ready
                use(true)
            } catch {
                if state == .preparing { state = .failed("The model couldn’t start on this iPhone. " + error.localizedDescription) }
            }
        }
    }

    /// Turning one model on turns the other off.
    private func use(_ on: Bool) {
        guard let app = AppModel.current, isOn(app.settings) != on else { return }
        turn(on, &app.settings)
        app.saveSettings()
    }

    func isOn(_ settings: FlowVoiceSettings) -> Bool { settings.offlineModel && settings.offlineEngine == model.engine }
    func turn(_ on: Bool, _ settings: inout FlowVoiceSettings) {
        settings.offlineModel = on
        if on { settings.offlineEngine = model.engine }
    }

    /// The files for a first download.
    private var needed: [OfflineModel.File] { model.files(for: chosen) }
    var downloadBytes: Int64 { needed.reduce(0) { $0 + $1.downloadBytes } }

    private func isHere(_ file: OfflineModel.File) -> Bool { file.isThere(in: folder) || file.isThere(in: incoming) }

    private func progress(_ current: Int64) -> Double {
        let done = needed.filter(isHere).reduce(0) { $0 + $1.downloadBytes }
        return min(1, Double(done + current) / Double(max(1, downloadBytes)))
    }

    private func download(_ file: OfflineModel.File) {
        let task = session.downloadTask(with: file.url)
        task.taskDescription = file.path
        task.countOfBytesClientExpectsToReceive = file.downloadBytes
        task.resume()
    }

    /// Moves finished files to where the model is read from.
    private func bring(_ files: [OfflineModel.File]) throws {
        for file in files where !file.isThere(in: folder) {
            let place = folder.appendingPathComponent(file.path)
            try FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: place)
            try FileManager.default.moveItem(at: incoming.appendingPathComponent(file.path), to: place)
        }
        var root = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try root.setResourceValues(values)
        refresh()
    }

    private func downloadNext() {
        guard case .downloading = state else { return }
        if let file = needed.first(where: { !isHere($0) }) { return download(file) }
        do {
            try bring(needed)
            try? FileManager.default.removeItem(at: incoming)
            prepare()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func finished(_ path: String, _ error: String?) {
        guard case .downloading = state else { return added(path, error) }
        if let error { state = .failed(error) } else { downloadNext() }
    }
}

// MARK: TinyASR's languages
extension OfflineModelStore {
    /// The ones to listen for. Before the first choice, what the iPhone's own languages suggest.
    var chosen: [String] {
        guard model.engine == .tiny, let settings = AppModel.current?.settings else { return [] }
        return settings.offlineLanguages == nil ? TinyLanguages.suggested(languageCode: settings.languageCode) : settings.tinyLanguages
    }

    func isPresent(_ code: String) -> Bool { TinyLanguages.pack(of: code).map { present.contains($0.id) } ?? false }

    private func refresh() {
        guard model.engine == .tiny else { return }
        present = Set(TinyLanguages.packs.filter { $0.file.isThere(in: folder) }.map(\.id))
    }

    private func choose(_ languages: [String]) {
        guard let app = AppModel.current, app.settings.offlineLanguages != languages else { return }
        let read = app.settings.offlineEngineReads(app.settings.languageCode)
        app.settings.offlineLanguages = languages
        // The main language was unticked, so the person speaks another one now. Apple Speech would read it otherwise.
        if isOn(app.settings), read, !app.settings.offlineEngineReads(app.settings.languageCode),
           let next = languages.lazy.compactMap(TinyLanguages.language).first(where: { !$0.localeCode.isEmpty }) {
            app.settings.languageCode = next.localeCode
        }
        app.saveSettings()
    }

    /// Keeps the files of 2.9 and 2.10, which had English and Hindi. Whether everything that is chosen is here.
    private func keepInstalledLanguages() -> Bool {
        guard model.engine == .tiny, OfflineModel.missing(model.files, in: folder) == nil, !present.isEmpty else {
            return model.engine != .tiny && OfflineModel.missing(model.files, in: folder) == nil
        }
        let here = (AppModel.current?.settings.tinyLanguages ?? []).filter(isPresent)
        choose(here.isEmpty ? TinyLanguages.packs.filter { present.contains($0.id) }.compactMap(\.languages.first?.code) : here)
        return true
    }

    /// Turns a language on or off, and downloads its file first when it isn't here.
    func toggle(_ language: TinyLanguage) {
        problem = nil
        let code = language.code
        guard state == .ready, !chosen.contains(code), !isPresent(code), let pack = TinyLanguages.pack(of: code) else {
            choose(TinyLanguages.toggling(code, in: chosen))
            return
        }
        if adding[pack.id] != nil {
            // Another language of a file that is on its way, or this one again to take it back.
            wanted = wanted.contains(code) ? wanted.filter { $0 != code } : wanted + [code]
            if !wanted.contains(where: { TinyLanguages.pack(of: $0) == pack }) { stopAdding(pack) }
            return
        }
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free, free < 200_000_000 { return problem = "Free up 200 MB of storage, then try again." }
        wanted += [code]
        adding[pack.id] = 0
        addNext()
    }

    func isWanted(_ code: String) -> Bool { wanted.contains(code) }

    private func stopAdding(_ pack: TinyPack) {
        adding[pack.id] = nil
        wanted = wanted.filter { TinyLanguages.pack(of: $0) != pack }
        session.getAllTasks { $0.filter { $0.taskDescription == pack.id }.forEach { $0.cancel() } }
        if current == pack.id { current = nil }
        addNext()
    }

    private func resumeAdding() {
        let packs = TinyLanguages.packs(for: wanted).filter { !present.contains($0.id) }
        guard !packs.isEmpty else { return wanted = [] }
        for pack in packs { adding[pack.id] = 0 }
        session.getAllTasks { tasks in
            let running = tasks.first { $0.state == .running || $0.state == .suspended }?.taskDescription
            Task { @MainActor in
                if let running, self.adding[running] != nil { self.current = running } else { self.addNext() }
            }
        }
    }

    private func addNext() {
        guard current == nil, let pack = TinyLanguages.packs(for: wanted).first(where: { adding[$0.id] != nil }) else { return }
        do {
            try FileManager.default.createDirectory(at: incoming, withIntermediateDirectories: true)
            current = pack.id
            if pack.file.isThere(in: incoming) { added(pack.id, nil) } else { download(pack.file) }
        } catch { problem = error.localizedDescription }
    }

    private func added(_ path: String, _ error: String?) {
        // A download that was taken back also ends here.
        guard adding[path] != nil, let pack = TinyLanguages.packs.first(where: { $0.id == path }) else { return }
        adding[path] = nil
        current = nil
        let codes = wanted.filter { TinyLanguages.pack(of: $0) == pack }
        wanted = wanted.filter { !codes.contains($0) }
        if let error {
            problem = error
        } else {
            do {
                try bring([pack.file])
                choose(codes.reduce(chosen) { $0.contains($1) ? $0 : TinyLanguages.toggling($1, in: $0) })
            } catch { problem = error.localizedDescription }
        }
        addNext()
        if adding.isEmpty { try? FileManager.default.removeItem(at: incoming) }
    }

    /// What would stay on without this file. Empty when it holds the last language, so it can't be removed.
    private func rest(without pack: TinyPack) -> [String] {
        let on = chosen.filter { TinyLanguages.pack(of: $0) != pack }
        return on.isEmpty ? Array(TinyLanguages.packs.filter { $0 != pack && present.contains($0.id) }.prefix(1).compactMap(\.languages.first?.code)) : on
    }

    func canRemove(_ pack: TinyPack) -> Bool { state == .ready && !rest(without: pack).isEmpty }

    func remove(_ pack: TinyPack) {
        guard canRemove(pack) else { return }
        choose(rest(without: pack))
        present.remove(pack.id)
        Task {
            // Also waits for a recording that is being read.
            await speech.unload()
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(pack.id))
            refresh()
        }
    }
}

extension OfflineModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            if case .downloading = state { return state = .downloading(progress(totalBytesWritten)) }
            guard let path = downloadTask.taskDescription, adding[path] != nil, totalBytesExpectedToWrite > 0 else { return }
            adding[path] = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        }
    }

    // The temporary file exists only until this returns, so it is checked and moved here.
    // A resumed download can answer 206, so only the checksum decides.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let file = known.first(where: { $0.path == downloadTask.taskDescription }),
              FileManager.default.fileExists(atPath: incoming.path),
              (try? SpeechFile.sha256(location)) == file.sha256 else { return }
        let place = incoming.appendingPathComponent(file.path)
        try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: place)
        if file.isPacked {
            // Named only once it is whole.
            let partial = place.appendingPathExtension("partial")
            try? FileManager.default.removeItem(at: partial)
            guard (try? SpeechFile.unpack(location, to: partial)) != nil else { return }
            try? FileManager.default.moveItem(at: partial, to: place)
        } else {
            try? FileManager.default.moveItem(at: location, to: place)
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        var problem: String?
        if let error {
            problem = "Download stopped. Finished parts are kept. " + error.localizedDescription
        } else if let path = task.taskDescription, !FileManager.default.fileExists(atPath: incoming.appendingPathComponent(path).path) {
            problem = "A downloaded file didn’t match its checksum or couldn’t be saved. Try again."
        }
        let path = task.taskDescription ?? ""
        Task { @MainActor [problem] in finished(path, problem) }
    }
}

/// Asks iOS for a little more running time after the app leaves the screen.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }
    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
