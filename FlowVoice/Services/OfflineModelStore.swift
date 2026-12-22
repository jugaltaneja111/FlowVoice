import Foundation
import UIKit
import FlowVoiceCore
import OfflineSpeech

/// Uses the downloaded model when it is on, and Apple Speech otherwise or if the model fails.
final class DeviceSpeechEngine: OnDeviceSpeechEngine, @unchecked Sendable {
    private let apple = AppleSpeechEngine()

    func transcribe(audioFileURL: URL, languageCode: String, hints: [String], requiresOnDevice: Bool) async throws -> TranscriptionResult {
        if let result = try await OfflineModelStore.shared.transcribe(audioFileURL, languageCode: languageCode) { return result }
        return try await apple.transcribe(audioFileURL: audioFileURL, languageCode: languageCode, hints: hints, requiresOnDevice: requiresOnDevice)
    }
}

/// Downloads, checks and sets up the offline speech model. iOS continues the download in the background.
@MainActor
final class OfflineModelStore: NSObject, ObservableObject {
    enum State: Equatable {
        case absent, downloading(Double), preparing, ready, failed(String)
    }

    static let shared = OfflineModelStore()
    static let supported = ProcessInfo.processInfo.physicalMemory >= OfflineModel.minimumMemory

    @Published private(set) var state = State.absent
    private let speech = OfflineSpeechModel()
    private let defaults = AppGroupConstants.sharedDefaults
    private var idle: Task<Void, Never>?
    private var started = false
    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.background(withIdentifier: "flowvoice.offline-model")
        configuration.sessionSendsLaunchEvents = false
        return URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }()

    nonisolated private static let root = URL.applicationSupportDirectory.appendingPathComponent("OfflineModel", isDirectory: true)
    nonisolated private static let folder = root.appendingPathComponent(String(OfflineModel.revision.prefix(8)), isDirectory: true)
    nonisolated private static let incoming = root.appendingPathComponent("incoming-" + OfflineModel.revision.prefix(8), isDirectory: true)

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { await self?.speech.unload() }
        }
        let installed = OfflineModel.missing(in: Self.folder) == nil
        if defaults.bool(forKey: OfflineModel.loadingKey) {
            // The app closed while the model was loading, most likely for lack of memory. Don't repeat that.
            defaults.set(false, forKey: OfflineModel.loadingKey)
            use(false)
            state = .failed("FlowVoice closed while loading the model, so it was turned off. Close other apps, then try again.")
        } else if installed, defaults.string(forKey: OfflineModel.readyKey) == OfflineModel.revision {
            state = .ready
        } else if installed {
            use(false)
            state = .failed("Setup didn’t finish.")
        } else if FileManager.default.fileExists(atPath: Self.incoming.path) {
            use(false)
            state = .downloading(progress(0))
            session.getAllTasks { tasks in
                if tasks.isEmpty { Task { @MainActor in self.downloadNext() } }
            }
        } else if AppModel.current?.settings.offlineModel == true {
            use(false)
        }
    }

    func install() {
        guard Self.supported else { return }
        if OfflineModel.missing(in: Self.folder) == nil { return prepare() }
        let free = (try? URL.homeDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        if let free, free < OfflineModel.freeSpaceNeeded {
            state = .failed("Free up 2 GB of storage, then try again.")
            return
        }
        do {
            try FileManager.default.createDirectory(at: Self.incoming, withIntermediateDirectories: true)
        } catch {
            state = .failed(error.localizedDescription)
            return
        }
        state = .downloading(progress(0))
        downloadNext()
    }

    func remove() {
        use(false)
        defaults.removeObject(forKey: OfflineModel.readyKey)
        state = .absent
        session.getAllTasks { $0.forEach { $0.cancel() } }
        Task {
            await speech.unload()
            // Removed again in case a file arrived while the download was being cancelled.
            try? FileManager.default.removeItem(at: Self.root)
        }
    }

    /// Returns nil when Apple Speech should be used.
    func transcribe(_ recording: URL, languageCode: String) async throws -> TranscriptionResult? {
        guard state == .ready, AppModel.current?.settings.offlineModel == true else { return nil }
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
            return try await speech.transcribe(recording, model: Self.folder, languageCode: languageCode)
        } catch {
            if error is CancellationError || KeyboardSpeechOutcome.isEmpty(error) { throw error }
            return nil
        }
    }

    private func load() async throws {
        defaults.set(true, forKey: OfflineModel.loadingKey)
        defer { defaults.set(false, forKey: OfflineModel.loadingKey) }
        try await speech.load(from: Self.folder)
    }

    private func prepare() {
        state = .preparing
        Task {
            let background = BackgroundTime()
            defer { background.end() }
            do {
                try await load()
                guard state == .preparing else { return }
                defaults.set(OfflineModel.revision, forKey: OfflineModel.readyKey)
                state = .ready
                use(true)
            } catch {
                if state == .preparing { state = .failed("The model couldn’t start on this iPhone. " + error.localizedDescription) }
            }
        }
    }

    private func use(_ on: Bool) {
        guard let model = AppModel.current, model.settings.offlineModel != on else { return }
        model.settings.offlineModel = on
        model.saveSettings()
    }

    private func progress(_ current: Int64) -> Double {
        let done = OfflineModel.files.filter {
            FileManager.default.fileExists(atPath: Self.incoming.appendingPathComponent($0.path).path)
        }.reduce(0) { $0 + $1.bytes }
        return min(1, Double(done + current) / Double(OfflineModel.totalBytes))
    }

    private func downloadNext() {
        guard case .downloading = state else { return }
        if let file = OfflineModel.missing(in: Self.incoming) {
            let task = session.downloadTask(with: file.url)
            task.taskDescription = file.path
            task.countOfBytesClientExpectsToReceive = file.bytes
            task.resume()
            return
        }
        do {
            try? FileManager.default.removeItem(at: Self.folder)
            try FileManager.default.moveItem(at: Self.incoming, to: Self.folder)
            var root = Self.root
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
        guard let file = OfflineModel.files.first(where: { $0.path == downloadTask.taskDescription }),
              FileManager.default.fileExists(atPath: Self.incoming.path),
              (try? OfflineSpeechModel.sha256(location)) == file.sha256 else { return }
        let place = Self.incoming.appendingPathComponent(file.path)
        try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: place)
        try? FileManager.default.moveItem(at: location, to: place)
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        var problem: String?
        if let error {
            problem = "Download stopped. Finished parts are kept. " + error.localizedDescription
        } else if let path = task.taskDescription, !FileManager.default.fileExists(atPath: Self.incoming.appendingPathComponent(path).path) {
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
