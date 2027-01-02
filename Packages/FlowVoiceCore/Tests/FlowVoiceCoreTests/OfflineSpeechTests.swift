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
        for model in OfflineEngine.allCases.map(\.model) {
            let files = model.files(for: ["en", "hi"])
            XCTAssertEqual(Set(files.map(\.path)).count, files.count)
            XCTAssertTrue(files.allSatisfy { $0.sha256.count == 64 && $0.url.absoluteString.contains(model.revision) })
            XCTAssertTrue(files.allSatisfy { $0.isPacked ? $0.downloadBytes < $0.bytes : $0.downloadBytes == $0.bytes })
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            XCTAssertEqual(OfflineModel.missing(files, in: folder), files[0])
            let first = folder.appendingPathComponent(files[0].path)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(count: 10).write(to: first)
            XCTAssertEqual(OfflineModel.missing(files, in: folder), files[0], "wrong size")
            try Data(count: Int(files[0].bytes)).write(to: first)
            XCTAssertEqual(OfflineModel.missing(files, in: folder), files[1])
        }
        XCTAssertEqual(Set(OfflineEngine.allCases.flatMap { [$0.model.readyKey, $0.model.loadingKey] }).count, 4)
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
        settings.offlineEngine = .tiny
        XCTAssertEqual(name(false), "On-device TinyASR")
        XCTAssertEqual(name(true), "On-device TinyASR")
        XCTAssertEqual(try JSONDecoder().decode(FlowVoiceSettings.self, from: JSONEncoder().encode(settings)), settings)
        settings.offlineModel = false
        XCTAssertEqual(name(true), "On-device Apple Speech")
        XCTAssertFalse(try JSONDecoder().decode(FlowVoiceSettings.self, from: Data("{}".utf8)).offlineModel)
    }

    func testTinyASRLeavesOtherLanguagesToAppleSpeech() {
        var settings = FlowVoiceSettings()
        settings.offlineModel = true
        settings.offlineEngine = .tiny
        for (code, engine) in [("en-IN", OfflineEngine.tiny), ("hi-IN", .tiny), ("fr-FR", nil), ("mr-IN", nil)] {
            settings.languageCode = code
            XCTAssertEqual(settings.activeOfflineModel(forKeyboard: false)?.engine, engine, code)
        }
        settings.offlineLanguages = ["mr", "fr"]
        for (code, engine) in [("en-IN", nil), ("hi-IN", nil), ("fr-CA", OfflineEngine.tiny), ("mr-IN", .tiny)] {
            settings.languageCode = code
            XCTAssertEqual(settings.activeOfflineModel(forKeyboard: false)?.engine, engine, code)
        }
        settings.offlineEngine = .nemotron
        XCTAssertEqual(settings.activeOfflineModel(forKeyboard: false)?.engine, .nemotron)
        XCTAssertNil(settings.activeOfflineModel(forKeyboard: true))
    }

    /// Settings saved by 2.8.1 keep Nemotron, and a name this version doesn't know keeps everything else.
    func testEarlierAndLaterSettingsStayReadable() throws {
        func read(_ json: String) throws -> FlowVoiceSettings { try JSONDecoder().decode(FlowVoiceSettings.self, from: Data(json.utf8)) }
        let earlier = try read(#"{"offlineModel":true,"offlineModelInKeyboard":true,"languageCode":"hi-IN"}"#)
        XCTAssertEqual(earlier.activeOfflineModel(forKeyboard: true)?.engine, .nemotron)
        XCTAssertNil(earlier.offlineLanguages)
        XCTAssertEqual(earlier.tinyLanguages, ["en", "hi"])
        XCTAssertTrue(earlier.paragraphs)
        XCTAssertEqual(try read(#"{"offlineLanguages":["xx"]}"#).tinyLanguages, ["en", "hi"])
        let later = try read(#"{"offlineModel":true,"offlineEngine":"something new","languageCode":"hi-IN","voiceCommands":true}"#)
        XCTAssertEqual(later.offlineEngine, .nemotron)
        XCTAssertEqual(later.languageCode, "hi-IN")
        XCTAssertTrue(later.voiceCommands)
    }
}
