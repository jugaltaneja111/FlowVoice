#if canImport(AVFoundation)
import AVFoundation
#endif
import Foundation

/// Raises a whispered recording to the level of normal speech before it is recognised. Speech models
/// return nothing for very faint speech. The whole recording gets one gain, so pauses stay quieter than words.
public enum QuietSpeech {
    /// The loud moments of normal speech close to a phone.
    static let target: Float = 0.12 * 32_768
    static let most: Float = 60
    /// Below this there is only the noise of the microphone.
    static let silence: Float = 8

    static func gain(_ samples: [Int16]) -> Float {
        let frame = 480
        guard samples.count >= frame else { return 1 }
        let levels = stride(from: 0, through: samples.count - frame, by: frame).map { start -> Float in
            var energy: Float = 0
            for i in start..<start + frame { let value = Float(samples[i]); energy += value * value }
            return (energy / Float(frame)).squareRoot()
        }.sorted()
        let level = levels[levels.count * 19 / 20]
        guard level > silence else { return 1 }
        let gain = min(most, target / level)
        return gain > 1.4 ? gain : 1
    }

    static func raise(_ samples: [Int16], by gain: Float) -> [Int16] {
        samples.map { sample in
            let value = Float(sample) / 32_768 * gain
            // A cough or a tap is rounded off instead of cut off.
            let size = abs(value)
            let soft = size <= 0.7 ? size : 0.7 + 0.29 * tanh((size - 0.7) / 0.29)
            return Int16(max(-32_767, min(32_767, (value < 0 ? -soft : soft) * 32_768)))
        }
    }

    /// A louder copy, for the caller to delete. Nil when the recording is loud enough already or cannot be read.
    public static func louder(_ url: URL, longest seconds: Double = 3_600) -> URL? {
        guard let samples = read(url, longest: seconds) else { return nil }
        let gain = gain(samples)
        guard gain > 1 else { return nil }
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("louder-\(UUID().uuidString).wav")
        let data = raise(samples, by: gain).withUnsafeBytes { Data($0) }
        do { try WAVWriter.write(pcm16le: data, sampleRate: 16_000, to: copy) } catch {
            try? FileManager.default.removeItem(at: copy)
            return nil
        }
        return copy
    }

    private static func read(_ url: URL, longest seconds: Double) -> [Int16]? {
        #if canImport(AVFoundation)
        guard let file = try? AVAudioFile(forReading: url), file.length > 0, Double(file.length) / file.processingFormat.sampleRate <= seconds,
              let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true),
              let converter = AVAudioConverter(from: file.processingFormat, to: format) else { return nil }
        var result: [Int16] = []
        while true {
            guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000) else { return nil }
            var problem: NSError?, failed = false
            let status = converter.convert(to: output, error: &problem) { count, status in
                guard file.framePosition < file.length, let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: max(count, 4_096)) else {
                    status.pointee = .endOfStream
                    return nil
                }
                do { try file.read(into: input) } catch { failed = true; status.pointee = .endOfStream; return nil }
                status.pointee = input.frameLength > 0 ? .haveData : .endOfStream
                return input.frameLength > 0 ? input : nil
            }
            if failed || problem != nil { return nil }
            if output.frameLength > 0, let data = output.int16ChannelData { result.append(contentsOf: UnsafeBufferPointer(start: data[0], count: Int(output.frameLength))) }
            if status != .haveData { return result }
        }
        #else
        guard let data = try? Data(contentsOf: url), data.count > RecordingFile.header, Double(data.count) / 32_000 <= seconds else { return nil }
        return data.dropFirst(RecordingFile.header).withUnsafeBytes { bytes in (0..<bytes.count / 2).map { bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) } }
        #endif
    }
}
