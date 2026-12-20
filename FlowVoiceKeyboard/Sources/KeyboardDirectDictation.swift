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

    func attach(to view: UIView) {
        capture.attach(to: view)
        capture.onStarted = { [weak self] in
            self?.isRecording = true
        }
        capture.onAudio = { [weak self] data, rms in
            self?.pcm.append(data)
            self?.onLevel?(rms)
        }
        capture.onEnded = { [weak self] _ in
            self?.isRecording = false
        }
    }

    func start() {
        pcm.removeAll(keepingCapacity: true)
        startedAt = Date()
        isRecording = true
        capture.start()
    }

    func cancel() {
        capture.stop()
        pcm.removeAll()
        isRecording = false
        startedAt = nil
    }

    func finish() async throws -> (url: URL, duration: TimeInterval, pcm: Data) {
        capture.stop()
        isRecording = false
        // Give WebKit a window to flush the last PCM chunks after endAudio/stopCapture.
        try await Task.sleep(nanoseconds: 500_000_000)
        let duration = Date().timeIntervalSince(startedAt ?? Date())
        startedAt = nil
        guard pcm.count > 1600 else {
            throw FlowVoiceAIError.onDeviceUnavailable("No speech was captured.")
        }
        let directory = AppGroupConstants.containerURL ?? FileManager.default.temporaryDirectory
        let url = directory.appendingPathComponent("keyboard-dictation.wav")
        try WAVWriter.write(pcm16le: pcm, sampleRate: Int(WebAudioCapture.sampleRate), to: url)
        return (url, max(duration, 0.4), pcm)
    }
}
