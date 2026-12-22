import XCTest
@testable import FlowVoiceCore

final class OfflineSpeechTests: XCTestCase {
    private func tone(_ seconds: Double, _ volume: Double) -> [Int16] {
        (0..<Int(seconds * 16_000)).map { Int16(volume * sin(Double($0) * 0.2)) }
    }

    private func covers(_ pieces: [Range<Int>], _ samples: [Int16]) {
        XCTAssertEqual(pieces.first?.lowerBound, 0)
        XCTAssertEqual(pieces.last?.upperBound, samples.count)
        for (a, b) in zip(pieces, pieces.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
    }

    func testShortDictationSplitsOnlyAtLongGaps() {
        let brief = tone(4, 5000) + tone(0.9, 0) + tone(4, 5000)
        XCTAssertEqual(SpeechPieces.split(brief).count, 1)
        let long = tone(4, 5000) + tone(2, 0) + tone(4, 5000)
        let pieces = SpeechPieces.split(long)
        XCTAssertEqual(pieces.count, 2)
        XCTAssertEqual(Double(pieces[0].upperBound) / 16_000, 5, accuracy: 0.1)
        covers(pieces, long)
    }

    func testLongRecordingSplitsAtShorterPausesAndKeepsQuietSpeech() {
        let recording = tone(12, 6000) + tone(0.8, 0) + tone(12, 250) + tone(0.8, 0) + tone(12, 6000)
        let pieces = SpeechPieces.split(recording)
        XCTAssertEqual(pieces.count, 3)
        covers(pieces, recording)
    }

    func testSpeechWithoutPausesIsCutBelowTwentyFiveSeconds() {
        let recording = tone(70, 5000)
        let pieces = SpeechPieces.split(recording)
        XCTAssertTrue(pieces.allSatisfy { $0.count <= 25 * 16_000 })
        covers(pieces, recording)
        XCTAssertEqual(SpeechPieces.split([]), [])
        XCTAssertEqual(SpeechPieces.split([1, 2, 3]), [0..<3])
        covers(SpeechPieces.split(tone(3, 0)), tone(3, 0))
    }

    func testModelFilesAreFixedAndMissingOnesAreFound() throws {
        XCTAssertEqual(Set(OfflineModel.files.map(\.path)).count, OfflineModel.files.count)
        XCTAssertTrue(OfflineModel.files.allSatisfy { $0.sha256.count == 64 && $0.url.absoluteString.contains(OfflineModel.revision) })
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertEqual(OfflineModel.missing(in: folder), OfflineModel.files[0])
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(count: 10).write(to: folder.appendingPathComponent(OfflineModel.files[0].path))
        XCTAssertEqual(OfflineModel.missing(in: folder), OfflineModel.files[0], "wrong size")
        try Data(count: Int(OfflineModel.files[0].bytes)).write(to: folder.appendingPathComponent(OfflineModel.files[0].path))
        XCTAssertEqual(OfflineModel.missing(in: folder), OfflineModel.files[1])
    }
}

extension OfflineSpeechTests {
    func testArabicScriptIsRetriedAsHindiExceptForItsOwnLanguages() {
        XCTAssertTrue(OfflineModel.mistookHindi("حزارو दूर", languageCode: "en-IN"))
        XCTAssertFalse(OfflineModel.mistookHindi("हज़ारों मील, so far", languageCode: "hi-IN"))
        XCTAssertFalse(OfflineModel.mistookHindi("بہت شکریہ", languageCode: "ur-PK"))
    }

    func testOfflineModelIsNamedOnlyWhereItRuns() throws {
        var settings = FlowVoiceSettings()
        func name(_ keyboard: Bool) -> String {
            SpeechEngineResolver.resolve(settings: settings, apiKey: nil, isOnline: true, forKeyboard: keyboard).summaryLabel
        }
        XCTAssertEqual(name(false), "On-device Apple Speech")
        settings.offlineModel = true
        XCTAssertEqual(name(false), "On-device Nemotron")
        XCTAssertEqual(name(true), "On-device Apple Speech")
        settings.offlineModelInKeyboard = true
        XCTAssertEqual(name(true), "On-device Nemotron")
        XCTAssertEqual(try JSONDecoder().decode(FlowVoiceSettings.self, from: JSONEncoder().encode(settings)), settings)
        settings.offlineModel = false
        XCTAssertEqual(name(true), "On-device Apple Speech")
        XCTAssertFalse(try JSONDecoder().decode(FlowVoiceSettings.self, from: Data("{}".utf8)).offlineModel)
    }
}
