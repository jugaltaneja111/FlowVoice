import FlowVoiceCore
import Foundation
import os
import TinyASR

/// Runs TinyASR: one model for English, one for Hindi that also writes the English words in it, and a detector that
/// picks between them for each phrase. The Android app does the same (Tiny.kt).
public final class TinySpeechModel: OfflineRecognizer, @unchecked Sendable {
    /// TinyASR's calls take a while and share their memory, so all of them run here, one at a time.
    private let queue = DispatchQueue(label: "flowvoice.tinyasr", qos: .userInitiated)
    // Used only on the queue.
    private var models: [String: OpaquePointer] = [:]
    private var detector: OpaquePointer?

    public init() {}

    deinit { free() }

    public func load(from folder: URL) async throws {
        try await run { _ in
            _ = try self.detector(folder)
            for file in [OfflineModel.hindi, OfflineModel.english] { _ = try self.model(file, folder) }
        }
    }

    public func unload() async { try? await run { _ in self.free() } }

    public func transcribe(_ recording: URL, model folder: URL, languageCode: String, hints: [String]) async throws -> TranscriptionResult {
        try await run { stopped in
            let samples = try SpeechFile.samples(recording)
            // TinyASR can write English words in the Hindi model but no Hindi in the English one, so English has to be clear.
            var language = "hi"
            var missed = false
            var segments: [TranscriptionSegmentResult] = []
            for piece in SpeechPieces.split(samples) {
                if stopped() { throw CancellationError() }
                let audio = samples[piece].map { Float($0) / 32_768 }
                guard let heard = try self.detect(audio, folder) else { continue }
                if heard.certainty >= 0.7 { language = heard.language }
                var words = try self.write(audio, language, hints, folder)
                if words.isEmpty, audio.count > 32_000 {
                    // Now and then it skips a phrase that has speech in it. Quiet on both sides usually brings the words back.
                    let quiet = [Float](repeating: 0, count: 8_000)
                    words = try self.write(quiet + audio + quiet, language, hints, folder)
                    if words.isEmpty { words = try self.write(quiet + audio + quiet, language == "hi" ? "en" : "hi", hints, folder) }
                    if words.isEmpty { missed = true }
                }
                guard !words.isEmpty else { continue }
                segments.append(TranscriptionSegmentResult(text: words, startTime: Double(piece.lowerBound) / 16_000,
                                                           endTime: Double(piece.upperBound) / 16_000))
            }
            guard !segments.isEmpty else {
                // Somebody spoke, so this is not an empty recording. Another engine can try it.
                if missed { throw FlowVoiceAIError.onDeviceUnavailable("TinyASR heard you but could not write it.") }
                throw FlowVoiceAIError.emptyTranscript
            }
            return TranscriptionResult(text: segments.map(\.text).joined(separator: " "), segments: segments,
                                       engine: .onDevice, providerName: OfflineModel.tiny.providerName)
        }
    }

    // MARK: On the queue

    private func run<T: Sendable>(_ work: @escaping (_ stopped: () -> Bool) throws -> T) async throws -> T {
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                queue.async { done.resume(with: Result { try work { cancelled.withLock { $0 } } }) }
            }
        } onCancel: { cancelled.withLock { $0 = true } }
    }

    private func free() {
        models.values.forEach { tinyasr_free($0) }
        models = [:]
        tinylid_free(detector)
        detector = nil
        // iOS otherwise keeps counting the freed memory against the app for a while.
        malloc_zone_pressure_relief(nil, 0)
    }

    private func model(_ file: String, _ folder: URL) throws -> OpaquePointer {
        if let loaded = models[file] { return loaded }
        var reason = [CChar](repeating: 0, count: 512)
        guard let fresh = tinyasr_load_file(folder.appendingPathComponent(file).path, folder.appendingPathComponent(OfflineModel.voices).path,
                                            &reason, reason.count) else { throw Self.problem(reason) }
        tinyasr_set_threads(fresh, Self.fastCores)
        models[file] = fresh
        return fresh
    }

    private func detector(_ folder: URL) throws -> OpaquePointer {
        if let detector { return detector }
        let model = try Data(contentsOf: folder.appendingPathComponent(OfflineModel.languages))
        let voices = try Data(contentsOf: folder.appendingPathComponent(OfflineModel.voices))
        let fresh = model.withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard let fresh, voices.withUnsafeBytes({ tinylid_set_vad(fresh, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) == 0 else {
            tinylid_free(fresh)
            throw FlowVoiceAIError.onDeviceUnavailable("TinyASR’s language detector couldn’t be read.")
        }
        detector = fresh
        return fresh
    }

    /// Nil when nobody spoke.
    private func detect(_ audio: [Float], _ folder: URL) throws -> (language: String, certainty: Float)? {
        var language = [CChar](repeating: 0, count: 32)
        var certainty: Float = 0
        guard tinylid_detect(try detector(folder), audio, audio.count, "en,hi", &language, language.count, &certainty) == 1 else { return nil }
        return (Self.text(language), certainty)
    }

    private struct Word: Decodable {
        let text: String
        let join: Bool?
    }

    private func write(_ audio: [Float], _ language: String, _ hints: [String], _ folder: URL) throws -> String {
        var reason = [CChar](repeating: 0, count: 512)
        let model = try model(language == "en" ? OfflineModel.english : OfflineModel.hindi, folder)
        guard let file = tinyasr_file_new(model, language, 0, &reason, reason.count) else { throw Self.problem(reason) }
        defer { tinyasr_file_free(file) }
        if !hints.isEmpty { tinyasr_file_set_context(file, nil, hints.joined(separator: " "), nil, 0) }
        tinyasr_file_push(file, audio, audio.count)
        tinyasr_file_finish(file)
        var result = ""
        while let piece = tinyasr_file_next(file) {
            for word in try JSONDecoder().decode([Word].self, from: Data(String(cString: piece).utf8)) {
                if !result.isEmpty, word.join != true { result += " " }
                result += word.text
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func text(_ bytes: [CChar]) -> String { bytes.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } }
    private static func problem(_ reason: [CChar]) -> Error { FlowVoiceAIError.onDeviceUnavailable("TinyASR: " + text(reason)) }

    /// Its steps wait for their slowest part, so only the fastest cores are used.
    private static let fastCores: UInt32 = {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0 else { return 2 }
        return UInt32(min(max(count, 1), 4))
    }()
}
