import FlowVoiceCore
import Foundation
import os
import TinyASR

/// Runs TinyASR in the languages that were chosen. A detector picks one of them for each phrase (TinyLanguageChoice),
/// and the file that holds it is loaded when it is needed.
public final class TinySpeechModel: OfflineRecognizer, @unchecked Sendable {
    /// A file takes over 100 MB of memory once loaded, and loads in a moment. So however many languages are on, no more
    /// are kept than the two that FlowVoice always had.
    private static let most = 2
    /// TinyASR's calls take a while and share their memory, so all of them run here, one at a time.
    private let queue = DispatchQueue(label: "flowvoice.tinyasr", qos: .userInitiated)
    // Used only on the queue. The file used last is at the end.
    private var models: [(pack: TinyPack, model: OpaquePointer)] = []
    private var detector: OpaquePointer?
    private var recent: String?

    public init() {}

    deinit { free() }

    public func load(from folder: URL, languages: [String]) async throws {
        try await run { _ in
            _ = try self.detector(folder)
            for pack in TinyLanguages.packs(for: languages).prefix(Self.most) { _ = try self.model(pack, folder) }
        }
    }

    public func unload() async { try? await run { _ in self.free() } }

    public func transcribe(_ recording: URL, model folder: URL, languageCode: String, languages: [String], hints: [String]) async throws -> TranscriptionResult {
        try await run { stopped in
            let samples = try SpeechFile.samples(recording)
            // The main language first.
            let main = languages.first { TinyLanguages.covers([$0], locale: languageCode) }
            let chosen = (main.map { [$0] } ?? []) + languages.filter { $0 != main }
            guard !chosen.isEmpty else { throw FlowVoiceAIError.onDeviceUnavailable("No TinyASR language is chosen.") }
            var choice = TinyLanguageChoice(chosen, recent: self.recent)
            var missed = false
            var segments: [TranscriptionSegmentResult] = []
            var letters: [String: Int] = [:], text = ""
            let pieces = SpeechPieces.split(samples)
            for piece in pieces {
                if stopped() { throw CancellationError() }
                let audio = samples[piece].map { Float($0) / 32_768 }
                guard let heard = try self.detect(audio, among: chosen, folder) else { continue }
                var language = choice.next(heard: heard.language, certainty: heard.certainty)
                var words = try self.write(audio, language, hints, folder)
                if words.isEmpty, audio.count > 32_000 {
                    // Now and then it skips a phrase that has speech in it. Quiet on both sides usually brings the words back.
                    let quiet = [Float](repeating: 0, count: 8_000)
                    words = try self.write(quiet + audio + quiet, language, hints, folder)
                    if words.isEmpty, let other = choice.other(than: language) {
                        words = try self.write(quiet + audio + quiet, other, hints, folder)
                        language = other
                    }
                    if words.isEmpty { missed = true }
                }
                // Two words alone are too short for the detector, and only the English model writes these well.
                if pieces.count == 1, audio.count < 48_000, language != "en", chosen.contains("en"), !ScratchThat.isCommand(words) {
                    let english = try self.write(audio, "en", hints, folder)
                    if ScratchThat.isCommand(english) { (words, language) = (english, "en") }
                }
                guard !words.isEmpty else { continue }
                letters[language, default: 0] += words.count
                text += (text.isEmpty || !TinyLanguages.usesSpaces(language) ? "" : " ") + words
                segments.append(TranscriptionSegmentResult(text: words, startTime: Double(piece.lowerBound) / 16_000,
                                                           endTime: Double(piece.upperBound) / 16_000))
            }
            self.recent = choice.sure
            guard !segments.isEmpty else {
                // Somebody spoke, so this is not an empty recording. Another engine can try it.
                if missed { throw FlowVoiceAIError.onDeviceUnavailable("TinyASR heard you but could not write it.") }
                throw FlowVoiceAIError.emptyTranscript
            }
            return TranscriptionResult(text: text, languageCode: letters.max { $0.value < $1.value }?.key, segments: segments,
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
        models.forEach { tinyasr_free($0.model) }
        models = []
        recent = nil
        tinylid_free(detector)
        detector = nil
        // iOS otherwise keeps counting the freed memory against the app for a while.
        malloc_zone_pressure_relief(nil, 0)
    }

    private func model(_ pack: TinyPack, _ folder: URL) throws -> OpaquePointer {
        if let at = models.firstIndex(where: { $0.pack == pack }) {
            let found = models.remove(at: at)
            models.append(found)
            return found.model
        }
        while models.count >= Self.most {
            tinyasr_free(models.removeFirst().model)
            malloc_zone_pressure_relief(nil, 0)
        }
        var reason = [CChar](repeating: 0, count: 512)
        guard let fresh = tinyasr_load_file(folder.appendingPathComponent(pack.file.path).path, folder.appendingPathComponent(OfflineModel.voices).path,
                                            &reason, reason.count) else { throw Self.problem(reason) }
        tinyasr_set_threads(fresh, Self.fastCores)
        models.append((pack, fresh))
        return fresh
    }

    private func detector(_ folder: URL) throws -> OpaquePointer {
        if let detector { return detector }
        let model = try Data(contentsOf: folder.appendingPathComponent(OfflineModel.detector))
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
    private func detect(_ audio: [Float], among languages: [String], _ folder: URL) throws -> (language: String, certainty: Float)? {
        var language = [CChar](repeating: 0, count: 32)
        var certainty: Float = 0
        guard tinylid_detect(try detector(folder), audio, audio.count, languages.joined(separator: ","), &language, language.count, &certainty) == 1 else { return nil }
        return (Self.text(language), certainty)
    }

    private struct Word: Decodable {
        let text: String
        let join: Bool?
    }

    private func write(_ audio: [Float], _ language: String, _ hints: [String], _ folder: URL) throws -> String {
        var reason = [CChar](repeating: 0, count: 512)
        guard let pack = TinyLanguages.pack(of: language) else { throw FlowVoiceAIError.onDeviceUnavailable("TinyASR doesn’t know \(language).") }
        let model = try model(pack, folder)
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
