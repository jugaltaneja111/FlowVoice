import XCTest
@testable import FlowVoiceCore

final class TinyLanguagesTests: XCTestCase {
    func testEveryLanguageHasItsFileAndAName() {
        XCTAssertEqual(TinyLanguages.packs.count, 37)
        XCTAssertEqual(TinyLanguages.all.count, 78)
        XCTAssertEqual(Set(TinyLanguages.all.map(\.name)).count, 78)
        XCTAssertEqual(Set(TinyLanguages.packs.map(\.file.sha256)).count, 37)
        for pack in TinyLanguages.packs {
            XCTAssertEqual(pack.file.sha256.count, 64)
            XCTAssertTrue((30_000_000...40_000_000).contains(pack.file.downloadBytes), pack.id)
            XCTAssertTrue(pack.file.url.absoluteString.hasSuffix("/models/\(pack.id).gz"))
            for language in pack.languages where !language.localeCode.isEmpty {
                XCTAssertTrue(LanguageCatalog.all.contains { $0.code == language.localeCode }, language.code)
                XCTAssertTrue(TinyLanguages.covers([language.code], locale: language.localeCode), language.code)
            }
        }
    }

    func testMarathiComesWithHindi() {
        XCTAssertEqual(TinyLanguages.pack(of: "mr"), TinyLanguages.pack(of: "hi"))
        XCTAssertEqual(TinyLanguages.packs(for: ["hi", "mr", "en", "xx"]).map(\.id), ["hi-mr-ur.tzf", "en-ru-uk.tzf"])
        // The same files as before, so nobody downloads them again.
        XCTAssertEqual(Set(OfflineModel.tiny.files(for: ["en", "hi"]).map(\.path)), ["hi-mr-ur.tzf", "en-ru-uk.tzf", "silero_vad.onnx", "tinylid.bin"])
    }

    func testLocalesFindTheirLanguage() {
        for (locale, code) in [("hi-IN", "hi"), ("nb-NO", "no-Bokmål"), ("nn-NO", "no-Nynorsk"), ("zh-TW", "zh-Hant"), ("zh-HK", "yue"), ("zh-CN", "zh-Hans"), ("es-MX", "es"), ("sr-RS", "sr")] {
            XCTAssertEqual(TinyLanguages.match(locale: locale)?.code, code, locale)
        }
        XCTAssertNil(TinyLanguages.match(locale: "sw-KE"))
        XCTAssertFalse(TinyLanguages.covers(["en", "hi"], locale: "mr-IN"))
    }

    func testFirstSuggestionFollowsTheIPhone() {
        XCTAssertEqual(TinyLanguages.suggested(languageCode: "en-IN", preferred: ["en-IN"], region: "IN"), ["en", "hi"])
        XCTAssertEqual(TinyLanguages.suggested(languageCode: "fr-FR", preferred: ["fr-FR", "en-GB"], region: "FR"), ["fr", "en"])
        XCTAssertEqual(TinyLanguages.suggested(languageCode: "sw-KE", preferred: ["sw-KE"], region: "KE"), ["en"])
        XCTAssertEqual(TinyLanguages.suggested(languageCode: "en-US", preferred: ["en-US", "es-US", "fr-FR", "de-DE"], region: "US").count, 3)
    }

    func testTickingKeepsOneWayOfWritingAndOneLanguage() {
        XCTAssertEqual(TinyLanguages.toggling("mr", in: ["en", "hi"]), ["en", "hi", "mr"])
        XCTAssertEqual(TinyLanguages.toggling("hi", in: ["en", "hi"]), ["en"])
        XCTAssertEqual(TinyLanguages.toggling("en", in: ["en"]), ["en"])
        XCTAssertEqual(TinyLanguages.toggling("uz-Cyrl", in: ["uz-Latn", "en"]), ["en", "uz-Cyrl"])
        XCTAssertEqual(TinyLanguages.toggling("ku-Sorani", in: ["ku-Kurmanji"]), ["ku-Kurmanji", "ku-Sorani"])
    }

    /// As in 2.10.0: the Hindi model also writes English, so English has to be clear.
    func testEnglishAndHindiAreChosenAsBefore() {
        var choice = TinyLanguageChoice(["en", "hi"])
        XCTAssertEqual(choice.next(heard: "en", certainty: 0.5), "hi")
        XCTAssertEqual(choice.next(heard: "en", certainty: 0.9), "en")
        XCTAssertEqual(choice.next(heard: "hi", certainty: 0.3), "en")
        XCTAssertEqual(choice.next(heard: "hi", certainty: 0.8), "hi")
        XCTAssertEqual(choice.next(heard: "en", certainty: 0.65), "hi")
        XCTAssertEqual(choice.other(than: "hi"), "en")
        XCTAssertEqual(choice.other(than: "en"), "hi")
        // The next recording starts with the one that can write both.
        var next = TinyLanguageChoice(["en", "hi"], recent: "en")
        XCTAssertEqual(next.next(heard: "en", certainty: 0.5), "hi")
    }

    func testUnsurePhrasesStayInTheLanguageOfTheOthers() {
        var choice = TinyLanguageChoice(["hi", "mr", "en"])
        XCTAssertEqual(choice.next(heard: "mr", certainty: 0.2), "mr", "the best guess when nothing is known yet")
        XCTAssertEqual(choice.next(heard: "ta", certainty: 0.9), "hi", "not one of the chosen")
        XCTAssertEqual(choice.next(heard: "mr", certainty: 0.9), "mr")
        XCTAssertEqual(choice.next(heard: "hi", certainty: 0.45), "mr")
        XCTAssertEqual(choice.sure, "mr")
        var next = TinyLanguageChoice(["hi", "mr", "en"], recent: "mr")
        XCTAssertEqual(next.next(heard: "hi", certainty: 0.3), "mr")
        var french = TinyLanguageChoice(["fr", "en"])
        XCTAssertEqual(french.next(heard: "en", certainty: 0.65), "en", "no mixing model")
        XCTAssertNil(TinyLanguageChoice(["fr"]).other(than: "fr"))
    }

    func testLanguageNamesOfOtherServices() {
        XCTAssertEqual(LanguageCatalog.twoLetters("eng"), "en")
        XCTAssertEqual(LanguageCatalog.twoLetters("hi-IN"), "hi")
        XCTAssertNil(LanguageCatalog.twoLetters(nil))
        XCTAssertNil(LanguageCatalog.twoLetters(""))
    }
}
