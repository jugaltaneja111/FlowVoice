import Foundation
import UIKit
import FlowVoiceCore

/// In-keyboard dictation using OpenWhispr's WKWebView microphone capture.
/// Keyboard extensions are refused native AVAudioEngine recording, but WebKit
/// can capture through getUserMedia when Full Access is granted.
@MainActor
final class KeyboardDirectDictation {
    var onLevel: ((Float) -> Void)?
    var onPartial: ((String) -> Void)?

    private let capture = WebAudioCapture()
    /// Written as it is spoken, so nothing is lost when iOS stops the keyboard.
    private var file: RecordingFile?
    private(set) var isRecording = false
    /// iOS stopped the microphone, for example because the screen turned off.
    private(set) var isPaused = false
    var onPause: (() -> Void)?
    var fileName: String? { file?.url.lastPathComponent }
    private var realtime: ElevenLabsRealtimeSession?
    private var realtimeReady = false
    private var pendingChunks: [Data] = []

    func attach(to view: UIView) {
        capture.attach(to: view)
        capture.onStarted = { [weak self] in
            self?.isRecording = true
            self?.isPaused = false
        }
        capture.onAudio = { [weak self] data, rms in
            guard let self else { return }
            self.file?.append(data)
            self.onLevel?(rms)
            self.forwardRealtime(data)
        }
        capture.onEnded = { [weak self] reason in
            guard let self else { return }
            self.isRecording = false
            guard reason != "stopped", self.file != nil else { return }
            self.isPaused = true
            // The live connection has a gap now. The whole file is transcribed instead.
            self.dropRealtime()
            self.onPause?()
        }
    }

    private func dropRealtime() {
        realtime?.close()
        realtime = nil
        realtimeReady = false
        pendingChunks.removeAll()
    }

    /// Takes over a recording that an earlier keyboard process left behind.
    func adopt(_ url: URL) -> Bool {
        guard RecordingFile.repair(url) > 0, let file = try? RecordingFile(url: url) else { return false }
        self.file = file
        isPaused = true
        return true
    }

    func resume() {
        guard file != nil, !isRecording else { return }
        isPaused = false
        isRecording = true
        capture.start()
    }

    func start(
        settings: FlowVoiceSettings,
        apiKey: String,
        useRealtime: Bool,
        keyterms: [String]
    ) throws {
        file?.close()
        let directory = AppGroupConstants.containerURL ?? FileManager.default.temporaryDirectory
        file = try RecordingFile(url: directory.appendingPathComponent(RecordingFile.newName()))
        pendingChunks.removeAll()
        isPaused = false
        isRecording = true
        realtimeReady = false
        realtime?.close()
        realtime = nil
        capture.start()
        guard useRealtime, !apiKey.isEmpty else { return }
        let session = ElevenLabsRealtimeSession()
        session.onPartial = { [weak self] text in
            Task { @MainActor in
                self?.onPartial?(text)
            }
        }
        realtime = session
        let url = ElevenLabsProtocol.realtimeURL(
            settings: settings.elevenLabs,
            languageCode: settings.languageCode,
            keyterms: keyterms
        )
        Task {
            do {
                try await session.connect(url: url, apiKey: apiKey)
                await MainActor.run {
                    self.realtimeReady = true
                    let queued = self.pendingChunks
                    self.pendingChunks.removeAll()
                    Task {
                        for chunk in queued {
                            try? await session.sendPCM(chunk)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    self.realtime = nil
                    self.realtimeReady = false
                }
            }
        }
    }

    func cancel() {
        let url = file?.url
        file?.close()
        file = nil
        capture.stop()
        if let url { try? FileManager.default.removeItem(at: url) }
        dropRealtime()
        isRecording = false
        isPaused = false
    }

    func finish() async throws -> (url: URL, duration: TimeInterval, realtimeText: String?) {
        guard let file else { throw FlowVoiceAIError.emptyTranscript }
        let running = isRecording
        capture.stop()
        isRecording = false
        isPaused = false
        // The last sound is still on its way from WebKit.
        if running { try await Task.sleep(nanoseconds: 500_000_000) }
        let duration = file.seconds
        file.close()
        self.file = nil
        guard !RecordingFile.isSilent(file.url) else {
            dropRealtime()
            try? FileManager.default.removeItem(at: file.url)
            throw FlowVoiceAIError.emptyTranscript
        }
        var realtimeText: String?
        if let realtime {
            realtimeText = try? await realtime.finish()
            dropRealtime()
        }
        return (file.url, max(duration, 0.01), realtimeText)
    }

    private func forwardRealtime(_ data: Data) {
        guard let realtime else { return }
        if realtimeReady {
            Task { try? await realtime.sendPCM(data) }
        } else {
            pendingChunks.append(data)
        }
    }
}
