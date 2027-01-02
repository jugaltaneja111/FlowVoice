import Foundation

/// A 16-bit mono WAV that is on disk from the first moment, so a recording outlives the process
/// that makes it. The header is brought up to date on close, or by `repair` after a crash.
public final class RecordingFile: @unchecked Sendable {
    public static let sampleRate = 16_000
    static let header = 44
    public let url: URL
    private let lock = NSLock()
    private var handle: FileHandle?
    private var written = 0

    /// Continues the file when it already exists.
    public init(url: URL) throws {
        self.url = url
        if !FileManager.default.fileExists(atPath: url.path) {
            try WAVWriter.write(pcm16le: Data(), sampleRate: Self.sampleRate, to: url)
            #if os(iOS)
            // Still writable while the phone is locked.
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                                  ofItemAtPath: url.path)
            #endif
        }
        let handle = try FileHandle(forUpdating: url)
        let end = Int(try handle.seekToEnd())
        guard end >= Self.header else { throw CocoaError(.fileReadCorruptFile) }
        // Half a sample at the end would turn everything after it into noise.
        written = (end - Self.header) / 2 * 2
        try handle.truncate(atOffset: UInt64(Self.header + written))
        try handle.seekToEnd()
        self.handle = handle
    }

    public var seconds: Double {
        lock.lock(); defer { lock.unlock() }
        return Double(written) / Double(Self.sampleRate * 2)
    }

    @discardableResult
    public func append(_ pcm: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let handle, !pcm.isEmpty, (try? handle.write(contentsOf: pcm)) != nil else { return false }
        written += pcm.count
        return true
    }

    public func close() {
        lock.lock(); defer { lock.unlock() }
        guard let handle else { return }
        Self.writeSizes(handle, written)
        try? handle.close()
        self.handle = nil
    }

    /// Makes a file left by a stopped process playable. Returns its length in seconds.
    @discardableResult
    public static func repair(_ url: URL) -> Double {
        guard FileManager.default.fileExists(atPath: url.path), let file = try? RecordingFile(url: url) else { return 0 }
        let seconds = file.seconds
        file.close()
        return seconds
    }

    public static func isSilent(_ url: URL) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > header + 1600 else { return true }
        return KeyboardSpeechOutcome.nearSilent(Data(data[header...]))
    }

    /// What was recorded so far, also while another process still writes it. Nil when nothing was said.
    public static func spoken(in url: URL) -> Data? {
        guard !isSilent(url), let data = try? Data(contentsOf: url), data.count > header else { return nil }
        return Data(data[header..<(header + (data.count - header) / 2 * 2)])
    }

    private static func writeSizes(_ handle: FileHandle, _ bytes: Int) {
        func put(_ value: Int, at offset: UInt64) {
            var little = UInt32(clamping: value).littleEndian
            try? handle.seek(toOffset: offset)
            try? handle.write(contentsOf: withUnsafeBytes(of: &little) { Data($0) })
        }
        put(36 + bytes, at: 4)
        put(bytes, at: 40)
    }

    public static func newName() -> String { "keyboard-dictation-\(UUID().uuidString).wav" }

    /// Only a plain name that this app gives its keyboard recordings.
    public static func isRecordingName(_ name: String) -> Bool {
        name == (name as NSString).lastPathComponent && name.hasPrefix("keyboard-dictation") && name.hasSuffix(".wav")
    }
}

/// The keyboard recording that is being made, so another process can finish it.
public struct OpenRecording: Codable, Equatable, Sendable {
    public var fileName: String
    public var sessionID: UUID
    public init(fileName: String, sessionID: UUID) { self.fileName = fileName; self.sessionID = sessionID }
}
