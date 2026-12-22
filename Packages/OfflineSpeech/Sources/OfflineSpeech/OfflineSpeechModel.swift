import AVFoundation
import CryptoKit
import FluidAudio
import FlowVoiceCore
import Foundation

/// Runs the downloaded Nemotron model. One recording at a time; the model stays loaded until `unload()`.
public actor OfflineSpeechModel {
    private var manager: StreamingNemotronMultilingualAsrManager?
    private var tail: Task<Void, Never>?
    /// For comparing against unsplit input in the Mac check.
    private let splitsAtPauses: Bool

    public init(splitsAtPauses: Bool = true) { self.splitsAtPauses = splitsAtPauses }

    /// The first load on a device also prepares the model for its chip and can take a few minutes.
    public func load(from folder: URL) async throws {
        try await exclusively { _ = try await self.loaded(folder) }
    }

    public func unload() async {
        try? await exclusively {
            await self.manager?.cleanup()
            self.manager = nil
        }
    }

    public func transcribe(_ recording: URL, model folder: URL, languageCode: String = "") async throws -> TranscriptionResult {
        try await exclusively {
            let samples = try Self.samples(recording)
            guard !samples.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
            let manager = try await self.loaded(folder)
            var segments: [TranscriptionSegmentResult] = []
            do {
                for piece in self.splitsAtPauses ? SpeechPieces.split(samples) : [samples.indices] {
                    try Task.checkCancellation()
                    let audio = samples[piece].map { Float($0) / 32_768 }
                    // Fixing the language to Hindi for everything makes the model fail on English.
                    var text = try await Self.hear(audio, "auto", manager)
                    if OfflineModel.mistookHindi(text, languageCode: languageCode) {
                        let again = try await Self.hear(audio, "hi-IN", manager)
                        if !again.isEmpty { text = again }
                    }
                    guard !text.isEmpty else { continue }
                    segments.append(TranscriptionSegmentResult(text: text, startTime: Double(piece.lowerBound) / 16_000,
                                                               endTime: Double(piece.upperBound) / 16_000))
                }
            } catch {
                await manager.reset()
                throw error
            }
            guard !segments.isEmpty else { throw FlowVoiceAIError.emptyTranscript }
            return TranscriptionResult(text: segments.map(\.text).joined(separator: " "), segments: segments,
                                       engine: .onDevice, providerName: OfflineModel.providerName)
        }
    }

    private static func hear(_ audio: [Float], _ language: String, _ manager: StreamingNemotronMultilingualAsrManager) async throws -> String {
        await manager.reset()
        await manager.setLanguage(language)
        _ = try await manager.process(samples: audio)
        return try await manager.finish().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func loaded(_ folder: URL) async throws -> StreamingNemotronMultilingualAsrManager {
        if let manager { return manager }
        let fresh = StreamingNemotronMultilingualAsrManager()
        try await fresh.loadModels(from: folder)
        manager = fresh
        return fresh
    }

    /// Actors allow other calls in while one waits, so recordings are queued here.
    private func exclusively<T: Sendable>(_ work: @escaping () async throws -> T) async throws -> T {
        let previous = tail
        let task = Task { () async throws -> T in
            await previous?.value
            try Task.checkCancellation()
            return try await work()
        }
        tail = Task { _ = try? await task.value }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    static func samples(_ url: URL) throws -> [Int16] {
        let file = try AVAudioFile(forReading: url)
        guard file.length > 0,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return [] }
        var result: [Int16] = []
        result.reserveCapacity(Int(Double(file.length) * 16_000 / file.processingFormat.sampleRate) + 16_000)
        var failure: Error?
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000) else { break }
            var problem: NSError?
            let status = converter.convert(to: output, error: &problem) { count, status in
                guard file.framePosition < file.length,
                      let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(count, 4096)) else {
                    status.pointee = .endOfStream
                    return nil
                }
                do { try file.read(into: input) } catch {
                    failure = error
                    status.pointee = .endOfStream
                    return nil
                }
                status.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                return input.frameLength > 0 ? input : nil
            }
            if let error = failure ?? problem { throw error }
            if output.frameLength > 0, let data = output.int16ChannelData {
                result.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(output.frameLength)))
            }
            if status != .haveData { break }
        }
        return result
    }

    public static func sha256(_ url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try autoreleasepool(invoking: { try handle.read(upToCount: 4 << 20) }), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
