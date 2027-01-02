import AVFoundation
import FlowVoiceCore

/// Keeps the microphone open and, while a keyboard dictation runs, writes it to a file. Sound that
/// arrives between dictations is dropped at once. iOS does not let an app start the microphone from
/// the background, so it has to be open already when the keyboard asks.
final class MicrophoneTap: @unchecked Sendable {
    private let lock = NSLock()
    private var engine: AVAudioEngine?
    private var file: RecordingFile?
    private var currentLevel: Float = 0
    private var quiet = false
    /// Shows the level of a whisper too.
    var isQuiet: Bool {
        get { lock.lock(); defer { lock.unlock() }; return quiet }
        set { lock.lock(); quiet = newValue; lock.unlock() }
    }

    var level: Float { lock.lock(); defer { lock.unlock() }; return currentLevel }
    var isRunning: Bool { engine?.isRunning == true }

    func start() throws {
        stop()
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              let target = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(RecordingFile.sampleRate), channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: format, to: target) else {
            throw NSError(domain: "FlowVoice", code: 2, userInfo: [NSLocalizedDescriptionKey: "The microphone is not available."])
        }
        converter.downmix = true
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.receive(buffer, converter, target)
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        self.engine = engine
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
    }

    func owns(_ object: Any?) -> Bool { engine != nil && (object as? AVAudioEngine) === engine }

    func record(to file: RecordingFile?) {
        lock.lock(); defer { lock.unlock() }
        self.file = file
        currentLevel = 0
        #if MICCHECK
        // A simulator hears nothing, so scripts/mic-check leaves a recording to be "spoken". Never in the app that is shipped.
        if let file, let spoken = AppGroupConstants.containerURL.flatMap({ try? Data(contentsOf: $0.appendingPathComponent("mic-check.pcm")) }) { file.append(spoken) }
        #endif
    }

    private func receive(_ buffer: AVAudioPCMBuffer, _ converter: AVAudioConverter, _ target: AVAudioFormat) {
        lock.lock()
        let file = self.file
        lock.unlock()
        guard let file else { return }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        var given = false
        var failure: NSError?
        converter.convert(to: output, error: &failure) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        guard failure == nil, output.frameLength > 0, let samples = output.int16ChannelData?[0] else { return }
        let count = Int(output.frameLength)
        file.append(Data(bytes: samples, count: count * 2))
        var energy: Float = 0
        for i in 0..<count { let value = Float(samples[i]) / 32768; energy += value * value }
        let decibels = 10 * log10(max(energy / Float(count), 1e-10))
        lock.lock()
        currentLevel = max(0, min(1, (decibels + (quiet ? 70 : 50)) / 50))
        lock.unlock()
    }
}
