import AVFoundation
import Combine
import Foundation
import FlowVoiceCore

/// Keeps a play-and-record session alive so the keyboard can dictate without
/// relaunching the container app on every utterance.
@MainActor
final class BackgroundAudioSessionController: ObservableObject {
    @Published private(set) var isActive = false

    private var silentEngine: AVAudioEngine?
    private var silentPlayer: AVAudioPlayerNode?
    private var heartbeatTimer: Timer?
    private let store = AppGroupStore()

    func activate(quietMode: Bool) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: quietMode ? .measurement : .default,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .mixWithOthers]
        )
        if quietMode, session.isInputGainSettable {
            try session.setInputGain(1.0)
        }
        try session.setActive(true)
        try startSilentKeepAliveIfNeeded()
        isActive = true
        publishHeartbeat()
        startHeartbeat()
    }

    func currentInputRouteName() -> String {
        let route = AVAudioSession.sharedInstance().currentRoute
        if let name = route.inputs.first?.portName, !name.isEmpty {
            return name
        }
        return "iPhone Microphone"
    }

    func deactivate() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
        silentPlayer?.stop()
        silentEngine?.stop()
        silentPlayer = nil
        silentEngine = nil
        isActive = false
        var snapshot = store.loadSnapshot()
        snapshot.audioSessionActive = false
        snapshot.lastHeartbeat = Date()
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        DarwinNotifier.post(DarwinNotificationName.heartbeat)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func publishHeartbeat() {
        var snapshot = store.loadSnapshot()
        snapshot.audioSessionActive = isActive
        snapshot.lastHeartbeat = Date()
        snapshot.updatedAt = Date()
        store.saveSnapshot(snapshot)
        DarwinNotifier.post(DarwinNotificationName.heartbeat)
    }

    private func startHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.publishHeartbeat()
            }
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
}
