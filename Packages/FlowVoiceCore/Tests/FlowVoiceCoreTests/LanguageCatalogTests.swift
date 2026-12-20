import XCTest
@testable import FlowVoiceCore

final class LanguageCatalogTests: XCTestCase {
    func testUnknownAndEmptyCodesFallBackToEnglishNotCatalan() {
        XCTAssertEqual(LanguageCatalog.language(for: "").code, "en-US")
        XCTAssertEqual(LanguageCatalog.language(for: "not-a-locale").code, "en-US")
        XCTAssertEqual(LanguageCatalog.sanitizedLanguageCode(nil), LanguageCatalog.resolvedDefaultLanguageCode())
        XCTAssertNotEqual(LanguageCatalog.defaultLanguageCode, "ca-ES")
        XCTAssertEqual(LanguageCatalog.all.sorted { $0.code < $1.code }.first?.code == "ca-ES", false)
    }

    func testResolvedDefaultUsesSupportedDeviceLanguage() {
        XCTAssertEqual(
            LanguageCatalog.resolvedDefaultLanguageCode(preferredLanguages: ["fr-FR"], current: Locale(identifier: "fr_FR")),
            "fr-FR"
        )
        XCTAssertEqual(
            LanguageCatalog.resolvedDefaultLanguageCode(preferredLanguages: ["ca-ES"], current: Locale(identifier: "ca_ES")),
            "ca-ES"
        )
    }

    func testResolvedDefaultFallsBackToEnglishWhenDeviceLanguageIsUnsupported() {
        XCTAssertEqual(
            LanguageCatalog.resolvedDefaultLanguageCode(preferredLanguages: ["xx-YY"], current: Locale(identifier: "xx_YY")),
            "en-US"
        )
        XCTAssertEqual(
            LanguageCatalog.resolvedDefaultLanguageCode(preferredLanguages: ["en-US"], current: Locale(identifier: "en_US")),
            "en-US"
        )
    }

    func testEnglishPrefixResolvesToEnglishUS() {
        XCTAssertEqual(LanguageCatalog.supportedMatch(for: "en"), "en-US")
        XCTAssertEqual(LanguageCatalog.sanitizedLanguageCode("en_GB"), "en-GB")
    }

    func testEmptySettingsStoreUsesResolvedDefaultLanguage() {
        let suite = "flowvoice.language.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = SettingsStore(defaults: defaults)
        let loaded = store.load()
        XCTAssertEqual(loaded.languageCode, LanguageCatalog.resolvedDefaultLanguageCode())
        XCTAssertNotEqual(loaded.languageCode, "")
        defaults.removePersistentDomain(forName: suite)
    }
}
