import XCTest
@testable import FlowVoiceCore

final class QuietSpeechTests: XCTestCase {
    private func tone(_ size: Double, seconds: Double = 2) -> [Int16] {
        (0..<Int(16_000 * seconds)).map { Int16(size * sin(Double($0) * 0.2)) }
    }
    private func file(_ samples: [Int16]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        try WAVWriter.write(pcm16le: samples.withUnsafeBytes { Data($0) }, sampleRate: 16_000, to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testGain() {
        XCTAssertEqual(QuietSpeech.gain(tone(200)), 27.8, accuracy: 0.5)
        XCTAssertEqual(QuietSpeech.gain(tone(30)), 60)
        // Normal speech, silence and nothing at all stay as they are.
        XCTAssertEqual(QuietSpeech.gain(tone(8_000)), 1)
        XCTAssertEqual(QuietSpeech.gain(tone(6)), 1)
        XCTAssertEqual(QuietSpeech.gain([]), 1)
    }

    func testLoudMomentsAreRoundedOff() {
        let raised = QuietSpeech.raise([0, 100, -100, 20_000, -32_768], by: 20)
        XCTAssertEqual(raised[0], 0)
        XCTAssertEqual(raised[1], 2_000, accuracy: 1)
        XCTAssertEqual(raised[2], -2_000, accuracy: 1)
        XCTAssertGreaterThan(raised[3], 30_000)
        XCTAssertLessThan(raised[4], -30_000)
    }

    func testLouderCopy() throws {
        let quiet = tone(200), url = try file(quiet)
        let copy = try XCTUnwrap(QuietSpeech.louder(url))
        defer { try? FileManager.default.removeItem(at: copy) }
        let data = try Data(contentsOf: copy)
        XCTAssertEqual(data.count, 44 + quiet.count * 2, accuracy: 200)
        let samples = data.dropFirst(44).withUnsafeBytes { bytes in (0..<bytes.count / 2).map { bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self) } }
        XCTAssertGreaterThan(samples.max()!, 5_000)
        XCTAssertNil(QuietSpeech.louder(try file(tone(8_000))))
        XCTAssertNil(QuietSpeech.louder(url, longest: 1))
        XCTAssertNil(QuietSpeech.louder(url.appendingPathExtension("missing")))
    }
}
