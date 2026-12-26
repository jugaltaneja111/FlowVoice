import XCTest
@testable import FlowVoiceCore

final class VoiceEditTests: XCTestCase {
    private func provider(_ change: (inout FlowVoiceSettings) -> Void, key: String = "k", online: Bool = true, apple: Bool = false) -> VoiceEdit.Provider? {
        var settings = FlowVoiceSettings.default
        change(&settings)
        return VoiceEdit(settings: settings, apiKey: key, isOnline: online, appleReady: apple).provider
    }
    func testTextStaysOnDeviceUnlessAllowed() {
        XCTAssertEqual(provider { $0.cloudProvider = .groq }, .cloud(CloudProviderKind.groq.displayName))
        XCTAssertNil(provider { $0.privacyMode = true })
        XCTAssertNil(provider { $0.hybridMode = .onDeviceOnly })
        XCTAssertEqual(provider({ $0.privacyMode = true }, apple: true), .apple)
        XCTAssertEqual(provider({ _ in }, online: false, apple: true), .apple)
        XCTAssertEqual(provider({ _ in }, key: " ", apple: true), .apple)
        XCTAssertNil(provider({ $0.hybridMode = .cloudOnly }, key: "", apple: true))
    }
    func testSurroundingSpaceAndPayload() throws {
        XCTAssertEqual(VoiceEdit.around(" old text\n", "new"), " new\n")
        XCTAssertEqual(VoiceEdit.around("a", "b "), "b")
        XCTAssertEqual(try VoiceEdit.payload("shorten \"it\"", "a/b"), #"{"instruction":"shorten \"it\"","text":"a/b"}"#)
    }
    func testActionsKeepOrChangeLetters() {
        XCTAssertEqual(VoiceEdit.Action.hinglish.letters("कल आना"), "Kal aana")
        XCTAssertEqual(VoiceEdit.Action.hindi.letters("कल आना"), "कल आना")
        XCTAssertEqual(VoiceEdit.Action.proofread.letters("कल आना"), "कल आना")
        XCTAssertEqual(VoiceEdit.Action.english.letters("Come tomorrow"), "Come tomorrow")
    }
    func testAppleIsNotAskedForHindiItCannotWrite() async throws {
        try XCTSkipIf(VoiceEdit.appleKnowsHindi)
        var settings = FlowVoiceSettings.default
        settings.privacyMode = true
        let edit = VoiceEdit(settings: settings, apiKey: "", isOnline: true, appleReady: true)
        for (action, text) in [(VoiceEdit.Action.hindi, "Come tomorrow"), (.hinglish, "Come tomorrow"), (.english, "कल आना"), (.proofread, "कल आना")] {
            do { _ = try await edit.apply(action, to: text); XCTFail("No error") }
            catch { XCTAssertTrue(error.localizedDescription.contains("Hindi"), error.localizedDescription) }
        }
    }
    func testReasoningModelsGetNoTemperature() {
        for model in ["gpt-5-mini", "GPT-5", "o3-mini", "gpt-6-luna", "gpt-6.1-terra"] { XCTAssertFalse(OpenAICompatibleClient.acceptsTemperature(model), model) }
        for model in ["gpt-4o-mini", "llama-3.3-70b-versatile", "openai/gpt-oss-20b"] { XCTAssertTrue(OpenAICompatibleClient.acceptsTemperature(model), model) }
    }
    func testRetiredModelsAreReplaced() {
        XCTAssertEqual(CloudEndpointConfig.current("llama-3.3-70b-versatile"), CloudEndpointConfig.groqDefault.chatModel)
        XCTAssertEqual(CloudEndpointConfig.current("gpt-4o-mini"), CloudEndpointConfig.openAIDefault.chatModel)
        for model in ["openai/gpt-oss-120b", "gpt-6-luna", "my-model"] { XCTAssertEqual(CloudEndpointConfig.current(model), model) }
        XCTAssertEqual(OpenAICompatibleClient.effort("openai/gpt-oss-120b"), "low")
        XCTAssertNil(OpenAICompatibleClient.effort("my-model"))
    }
    func testCustomService() throws {
        XCTAssertEqual(CloudEndpointConfig.address(" https://openrouter.ai/api/v1/ "), "https://openrouter.ai/api/v1")
        XCTAssertEqual(CloudEndpointConfig.address("api.example.com/v1/chat/completions?x=1"), "https://api.example.com/v1")
        for bad in ["", "http://a.b/v1", "https://me:pass@a.b", "not an address", "ftp://a.b"] { XCTAssertNil(CloudEndpointConfig.address(bad), bad) }
        XCTAssertEqual(OpenAICompatibleClient.modelNames(Data(#"{"data":[{"id":"b"},{"id":"a","type":"chat"},{"id":"v","type":"embedding"}]}"#.utf8)), ["a", "b"])
        XCTAssertEqual(OpenAICompatibleClient.modelNames(Data(#"[{"name":"q"}]"#.utf8)), ["q"])
        XCTAssertEqual(OpenAICompatibleClient.modelNames(Data("<html>".utf8)), [])
        var settings = FlowVoiceSettings.default
        settings.cloudProvider = .custom
        XCTAssertFalse(settings.cloudReady(key: "key"))
        settings.custom.baseURL = "api.example.com/v1"
        settings.custom.chatModel = "gpt-4o-mini"
        XCTAssertTrue(settings.cloudReady(key: ""))
        let read = try JSONDecoder().decode(FlowVoiceSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(read.activeCloudConfig.baseURL, "https://api.example.com/v1")
        XCTAssertEqual(read.custom.chatModel, "gpt-4o-mini")
    }
    func testEnglishLettersSetting() async {
        let words = [DictionaryEntryDTO(term: "Jugal", spokenForms: ["जुगल"]), DictionaryEntryDTO(term: "Kaal", spokenForms: ["kal"])]
        func write(_ mode: WritingMode, _ on: Bool) async -> String {
            await WritingPlan("जुगल कल आएगा", mode: mode, commands: false, englishLetters: on, tone: .casual, context: .none)
                .cleanLocally(dictionary: words, snippets: [], language: "hi-IN")
        }
        let converted = await write(.natural, true), hinglish = await write(.hinglish, false)
        let off = await write(.natural, false), verbatim = await write(.verbatim, true)
        XCTAssertTrue(converted.hasPrefix("Jugal Kaal aayega"), converted)
        XCTAssertTrue(hinglish.hasPrefix("Jugal Kaal aayega"), hinglish)
        XCTAssertTrue(off.contains("कल"), off)
        XCTAssertEqual(verbatim, "जुगल कल आएगा")
    }
    func testNewSettingsSurviveOldData() throws {
        let old = try JSONDecoder().decode(FlowVoiceSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(old.englishLetters)
        XCTAssertTrue(old.learnFromCorrections)
    }
    func testDictionaryTermWithDollarSign() {
        XCTAssertEqual(DictionaryCorrector().apply(to: "pay cash", entries: [.init(term: "A$1", spokenForms: ["cash"])]), "pay A$1")
    }
}
