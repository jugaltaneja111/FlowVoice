import AVFoundation
import Combine
import Foundation
import UIKit
import FlowVoiceCore

/// The app's audio session. It serves recordings made in the app, and a microphone session that the
/// keyboard records through, which continues while the screen is off.
@MainActor
final class BackgroundAudioSessionController: ObservableObject {
    /// The session is in use, by the app or for the keyboard.
    @Published private(set) var isActive = false
    /// The microphone is open for the keyboard.
    @Published private(set) var isListening = false
    /// A keyboard dictation is being recorded.
    @Published private(set) var isCapturing = false
    @Published private(set) var captureStarted: Date?

    static let longestRecording: Double = 3600
    var level: Float { tap.level }
    /// Minutes that the microphone stays ready after a dictation. Zero means no limit.
    var idleMinutes: () -> Int = { 15 }

    private let tap = MicrophoneTap()
    private var file: RecordingFile?
    private var open: OpenRecording?
    private var silentEngine: AVAudioEngine?
    private var silentPlayer: AVAudioPlayerNode?
    private var heartbeatTimer: Timer?
    private var idleTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var resumeListening = false
    private var interrupted = false
    private let store = AppGroupStore()

    init() {
        store.saveHeartbeat(active: false)
        observe(AVAudioSession.interruptionNotification) { controller, note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            controller.interruption(began: type == .began)
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { controller, _ in controller.restart() }
        // Such as headphones being connected. The engine has stopped by itself.
        observe(.AVAudioEngineConfigurationChange) { controller, note in
            if controller.tap.owns(note.object) { controller.restart() }
        }
    }

    private func observe(_ name: Notification.Name, _ action: @escaping @MainActor (BackgroundAudioSessionController, Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated { if let self { action(self, note) } }
        })
    }

    // MARK: Recordings made in the app
    func activate(quietMode: Bool) throws {
        guard !isCapturing else {
            throw NSError(domain: "FlowVoice", code: 3, userInfo: [NSLocalizedDescriptionKey: "Finish the keyboard dictation first."])
        }
        if isListening { closeMicrophone(); resumeListening = true }
        idleTimer?.invalidate()
        try configure(quietMode: quietMode)
        try startSilentKeepAliveIfNeeded()
        isActive = true
    }

    /// The app's recorder has stopped. The session stays a little longer, so a long recording can
    /// still be processed after the app is left.
    func recordingEnded() {
        guard isActive, !isListening else { return }
        if resumeListening, UIApplication.shared.applicationState == .active {
            resumeListening = false
            if (try? startListening(quietMode: false)) != nil { return }
        }
        resumeListening = false
        arm(minutes: 5)
    }

    // MARK: The keyboard's microphone
    func startListening(quietMode: Bool) throws {
        tap.isQuiet = quietMode
        if isListening, tap.isRunning { heartbeat(); return }
        try configure(quietMode: quietMode)
        try tap.start()
        stopSilence()
        isActive = true
        isListening = true
        interrupted = false
        heartbeat()
        heartbeatTimer?.invalidate()
        heartbeatTimer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heartbeat() }
        }
        arm(minutes: idleMinutes())
    }

    /// `earlier` is what the keyboard recorded before the app took over.
    func beginCapture(_ recording: OpenRecording, in folder: URL, after earlier: Data? = nil) throws {
        dropTakenRecording()
        guard isListening, !isCapturing else { throw CocoaError(.fileWriteUnknown) }
        if !tap.isRunning { try tap.start() }
        let file = try RecordingFile(url: folder.appendingPathComponent(recording.fileName))
        if let earlier { file.append(earlier) }
        self.file = file
        open = recording
        // Lets the keyboard finish the recording if iOS ends the app.
        store.saveOpenRecording(recording)
        tap.record(to: file)
        isCapturing = true
        captureStarted = Date()
        idleTimer?.invalidate()
        store.saveHeartbeat(active: isListening, capturing: true)
    }

    /// The keyboard took over the recording while iOS had stopped the app.
    private func dropTakenRecording() {
        guard isCapturing, store.loadOpenRecording() != open else { return }
        _ = endCapture()
    }

    func endCapture() -> (url: URL, duration: TimeInterval)? {
        guard isCapturing else { return nil }
        tap.record(to: nil)
        isCapturing = false
        captureStarted = nil
        defer {
            file = nil
            open = nil
            if interrupted { deactivate() } else { arm(minutes: idleMinutes()) }
        }
        guard let file else { return nil }
        let seconds = file.seconds
        file.close()
        return (file.url, seconds)
    }

    func cancelCapture() {
        if let result = endCapture() { try? FileManager.default.removeItem(at: result.url) }
    }

    func deactivate() {
        guard !isCapturing else { return }
        closeMicrophone()
        stopSilence()
        idleTimer?.invalidate()
        isActive = false
        resumeListening = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func currentInputRouteName() -> String {
        let route = AVAudioSession.sharedInstance().currentRoute
        if let name = route.inputs.first?.portName, !name.isEmpty { return name }
        return "iPhone Microphone"
    }

    // MARK: Interruptions
    private func interruption(began: Bool) {
        guard isListening else { return }
        if began {
            // Such as a phone call. What was said so far stays in the file, and recording continues
            // after the call when iOS allows it.
            interrupted = true
            if !isCapturing { deactivate() }
        } else {
            restart()
        }
    }

    private func restart() {
        guard isListening else { return }
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            try tap.start()
            interrupted = false
        } catch {
            interrupted = true
            if !isCapturing { deactivate() }
        }
    }

    // MARK: Details
    private func configure(quietMode: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP, .mixWithOthers]
        // Keeps music on newer AirPods at full quality while the microphone is open.
        if #available(iOS 26.0, *) { options.insert(.bluetoothHighQualityRecording) }
        // Not `.measurement`: it turns off the processing that lifts a quiet voice.
        try session.setCategory(.playAndRecord, mode: .default, options: options)
        if quietMode, session.isInputGainSettable { try? session.setInputGain(1.0) }
        try session.setActive(true)
    }

    private func heartbeat() {
        dropTakenRecording()
        store.saveHeartbeat(active: isListening, capturing: isCapturing)
        DarwinNotifier.post(DarwinNotificationName.heartbeat)
        if let file, file.seconds > Self.longestRecording { tap.record(to: nil) }
    }

    private func closeMicrophone() {
        guard isListening else { return }
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        tap.stop()
        isListening = false
        heartbeat()
    }

    private func arm(minutes: Int) {
        idleTimer?.invalidate()
        guard minutes > 0 else { return }
        idleTimer = .scheduledTimer(withTimeInterval: Double(minutes) * 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.deactivate() }
        }
    }

    private func startSilentKeepAliveIfNeeded() throws {
        if silentEngine != nil { return }
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0
        let frameCount = AVAudioFrameCount(4_410)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else { return }
        buffer.frameLength = frameCount
        try engine.start()
        player.scheduleBuffer(buffer, at: nil, options: .loops)
        player.play()
        silentPlayer = player
        silentEngine = engine
    }

    private func stopSilence() {
        silentPlayer?.stop()
        silentEngine?.stop()
        silentPlayer = nil
        silentEngine = nil
    }
}
