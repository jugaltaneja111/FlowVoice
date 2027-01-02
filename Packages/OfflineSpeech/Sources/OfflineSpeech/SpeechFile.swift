import AVFoundation
import Compression
import CryptoKit
import FlowVoiceCore
import Foundation

/// A downloaded speech model. It stays loaded until `unload()`.
public protocol OfflineRecognizer: Sendable {
    /// `languages` are the chosen ones, for a model that has them apart.
    func load(from folder: URL, languages: [String]) async throws
    func unload() async
    /// `hints` are names and words that may be said.
    func transcribe(_ recording: URL, model folder: URL, languageCode: String, languages: [String], hints: [String]) async throws -> TranscriptionResult
}

public enum SpeechFile {
    /// The recording as 16 kHz mono.
    public static func samples(_ url: URL) throws -> [Int16] {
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

    /// Unpacks a .gz file made of one part. The checksum of the download was already checked.
    public static func unpack(_ packed: URL, to place: URL) throws {
        let input = try FileHandle(forReadingFrom: packed)
        defer { try? input.close() }
        let start = try input.read(upToCount: 65_536) ?? Data()
        let bytes = [UInt8](start)
        guard bytes.count > 18, bytes[0] == 0x1f, bytes[1] == 0x8b, bytes[2] == 8 else { throw CocoaError(.fileReadCorruptFile) }
        // A fixed header, then optional parts in this order: extra, name, comment, checksum.
        let flags = bytes[3]
        var at = 10
        if flags & 4 != 0 { at += 2 + Int(bytes[10]) + Int(bytes[11]) << 8 }
        for flag in [UInt8(8), 16] where flags & flag != 0 {
            while at < bytes.count, bytes[at] != 0 { at += 1 }
            at += 1
        }
        if flags & 2 != 0 { at += 2 }
        guard at < bytes.count else { throw CocoaError(.fileReadCorruptFile) }
        // The last eight bytes are the file's own checksum and size.
        var left = Int(try input.seekToEnd()) - at - 8
        try input.seek(toOffset: UInt64(at))
        guard FileManager.default.createFile(atPath: place.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let output = try FileHandle(forWritingTo: place)
        defer { try? output.close() }
        let filter = try OutputFilter(.decompress, using: .zlib) { data in
            if let data { try output.write(contentsOf: data) }
        }
        while left > 0, let data = try autoreleasepool(invoking: { try input.read(upToCount: min(left, 1 << 20)) }), !data.isEmpty {
            try filter.write(data)
            left -= data.count
        }
        try filter.finalize()
    }
}
