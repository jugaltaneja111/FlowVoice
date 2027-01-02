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
    nonisolated let model: OfflineModel
    let supported: Bool
    private let speech: any OfflineRecognizer
    private let sessionName: String
    private let defaults = AppGroupConstants.sharedDefaults
    private var idle: Task<Void, Never>?
    private var started = false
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
        let installed = model.missing(in: folder) == nil
        if defaults.bool(forKey: model.loadingKey) {
            // The app closed while the model was loading, most likely for lack of memory. Don't repeat that.
            defaults.set(false, forKey: model.loadingKey)
            use(false)
            state = .failed("FlowVoice closed while loading the model, so it was turned off. Close other apps, then try again.")
        } else if installed, defaults.string(forKey: model.readyKey) == model.revision {
            state = .ready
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
        if model.missing(in: folder) == nil { return prepare() }
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free, free < model.freeSpaceNeeded {
            state = .failed("Free up \(ByteCountFormatter.string(fromByteCount: model.freeSpaceNeeded, countStyle: .file)) of storage, then try again.")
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
        session.getAllTasks { $0.forEach { $0.cancel() } }
        Task {
            await speech.unload()
            // Removed again in case a file arrived while the download was being cancelled.
            try? FileManager.default.removeItem(at: root)
        }
    }

    /// Returns nil when Apple Speech should be used.
    static func transcribe(_ recording: URL, languageCode: String, hints: [String]) async throws -> TranscriptionResult? {
        guard let settings = AppModel.current?.settings, settings.offlineModel, settings.offlineEngine.understands(languageCode),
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
            try await load()
            return try await speech.transcribe(recording, model: folder, languageCode: languageCode, hints: hints)
        } catch {
            if error is CancellationError || KeyboardSpeechOutcome.isEmpty(error) { throw error }
            return nil
        }
    }

    private func load() async throws {
        defaults.set(true, forKey: model.loadingKey)
        defer { defaults.set(false, forKey: model.loadingKey) }
        try await speech.load(from: folder)
    }

    private func prepare() {
        state = .preparing
        Task {
            let background = BackgroundTime()
            defer { background.end() }
            do {
                try await load()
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

    private func progress(_ current: Int64) -> Double {
        let done = model.files.filter {
            FileManager.default.fileExists(atPath: incoming.appendingPathComponent($0.path).path)
        }.reduce(0) { $0 + $1.downloadBytes }
        return min(1, Double(done + current) / Double(model.totalBytes))
    }

    private func downloadNext() {
        guard case .downloading = state else { return }
        if let file = model.missing(in: incoming) {
            let task = session.downloadTask(with: file.url)
            task.taskDescription = file.path
            task.countOfBytesClientExpectsToReceive = file.downloadBytes
            task.resume()
            return
        }
        do {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.moveItem(at: incoming, to: folder)
            var root = root
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try root.setResourceValues(values)
            prepare()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func finished(_ error: String?) {
        guard case .downloading = state else { return }
        if let error { state = .failed(error) } else { downloadNext() }
    }
}

extension OfflineModelStore: URLSessionDownloadDelegate {
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                                totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        Task { @MainActor in
            if case .downloading = state { state = .downloading(progress(totalBytesWritten)) }
        }
    }

    // The temporary file exists only until this returns, so it is checked and moved here.
    // A resumed download can answer 206, so only the checksum decides.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let file = model.files.first(where: { $0.path == downloadTask.taskDescription }),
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
        Task { @MainActor [problem] in finished(problem) }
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
