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
    private var pcm = Data()
    private var startedAt: Date?
    private(set) var isRecording = false
    private var realtime: ElevenLabsRealtimeSession?
    private var realtimeReady = false
    private var pendingChunks: [Data] = []

    func attach(to view: UIView) {
        capture.attach(to: view)
        capture.onStarted = { [weak self] in
            self?.isRecording = true
        }
        capture.onAudio = { [weak self] data, rms in
            guard let self else { return }
            self.pcm.append(data)
            self.onLevel?(rms)
            self.forwardRealtime(data)
        }
        capture.onEnded = { [weak self] _ in
            self?.isRecording = false
        }
    }

    func start(
        settings: FlowVoiceSettings,
        apiKey: String,
        useRealtime: Bool,
        keyterms: [String]
    ) {
        pcm.removeAll(keepingCapacity: true)
        pendingChunks.removeAll()
        startedAt = Date()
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

    func start() {
        start(settings: .default, apiKey: "", useRealtime: false, keyterms: [])
    }

    func cancel() {
        capture.stop()
        pcm.removeAll()
        pendingChunks.removeAll()
        realtime?.close()
        realtime = nil
        realtimeReady = false
        isRecording = false
        startedAt = nil
    }

    func finish() async throws -> (url: URL, duration: TimeInterval, pcm: Data, realtimeText: String?) {
        capture.stop()
        isRecording = false
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        try await Task.sleep(nanoseconds: 500_000_000)
        startedAt = nil
        guard pcm.count > 1600, !KeyboardSpeechOutcome.nearSilent(pcm) else {
            realtime?.close()
            realtime = nil
            throw FlowVoiceAIError.emptyTranscript
        }
        var realtimeText: String?
        if let realtime {
            realtimeText = try? await realtime.finish()
            realtime.close()
            self.realtime = nil
        }
        let directory = AppGroupConstants.containerURL ?? FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("keyboard-dictation-\(UUID().uuidString).wav")
        try WAVWriter.write(pcm16le: pcm, sampleRate: Int(WebAudioCapture.sampleRate), to: url)
        return (url, max(duration, 0.01), pcm, realtimeText)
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
