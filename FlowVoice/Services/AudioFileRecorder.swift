import AVFoundation
import Combine
import Foundation

@MainActor
final class AudioFileRecorder: NSObject, ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var isPaused = false
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var level: Float = 0
    @Published private(set) var fileURL: URL?

    private var recorder: AVAudioRecorder?
    private var quietMode = false
    private var meterTimer: Timer?
    private var startedAt: Date?
    private var accumulated: TimeInterval = 0
    private var interruptions: NSObjectProtocol?
    private var interrupted = false
    var onEnd: (() -> Void)?

    override init() {
        super.init()
        // iOS pauses the recorder during a call. Continue when the call ends.
        interruptions = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { self?.interruption(began: began) }
        }
    }

    private func interruption(began: Bool) {
        guard isRecording else { return }
        if began, !isPaused {
            pause()
            interrupted = true
        } else if !began, interrupted {
            interrupted = false
            try? AVAudioSession.sharedInstance().setActive(true)
            resume()
        }
    }

    func start(quietMode: Bool, sessionPrepared: Bool = false) throws -> URL {
        guard !isRecording else { throw CocoaError(.fileWriteUnknown) }
        self.quietMode = quietMode
        if !sessionPrepared { try configureSession(quietMode: quietMode) }
        let url = Self.makeRecordingURL()
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        recorder.prepareToRecord()
        guard recorder.record() else {
            throw NSError(domain: "FlowVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: "Unable to start recording."])
        }
        self.recorder = recorder
        self.fileURL = url
        self.isRecording = true
        self.isPaused = false
        self.startedAt = Date()
        self.accumulated = 0
        self.elapsed = 0
        startMetering()
        return url
    }

    func pause() {
        recorder?.pause()
        isPaused = true
        if let startedAt {
            accumulated += Date().timeIntervalSince(startedAt)
        }
        startedAt = nil
    }

    func resume() {
        recorder?.record()
        isPaused = false
        startedAt = Date()
    }

    func stop() -> (url: URL, duration: TimeInterval)? {
        guard isRecording else { return nil }
        recorder?.stop()
        stopMetering()
        isRecording = false
        isPaused = false
        if let startedAt {
            accumulated += Date().timeIntervalSince(startedAt)
        }
        elapsed = accumulated
        startedAt = nil
        interrupted = false
        onEnd?()
        guard let fileURL else { return nil }
        return (fileURL, accumulated)
    }

    func cancel() {
        guard isRecording else { return }
        recorder?.stop()
        stopMetering()
        if let fileURL {
            try? FileManager.default.removeItem(at: fileURL)
        }
        recorder = nil
        fileURL = nil
        isRecording = false
        isPaused = false
        elapsed = 0
        level = 0
        interrupted = false
        onEnd?()
    }

    private func configureSession(quietMode: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
        )
        if quietMode, session.isInputGainSettable {
            try session.setInputGain(1.0)
        }
        try session.setActive(true)
    }

    private func startMetering() {
        meterTimer?.invalidate()
        meterTimer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func stopMetering() {
        meterTimer?.invalidate()
        meterTimer = nil
        level = 0
    }

    private func tick() {
        recorder?.updateMeters()
        let power = recorder?.averagePower(forChannel: 0) ?? -160
        let normalized = max(0, min(1, (power + (quietMode ? 70 : 50)) / 50))
        level = normalized
        if let startedAt, !isPaused {
            elapsed = accumulated + Date().timeIntervalSince(startedAt)
        }
    }

    static var directory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Recordings", isDirectory: true)
    }

    static func makeRecordingURL() -> URL {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("\(UUID().uuidString).m4a")
    }
}
