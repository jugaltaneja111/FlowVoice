import XCTest
@testable import FlowVoiceCore

final class ElevenLabsProtocolTests: XCTestCase {
    func testBatchMultipartUsesResolvedCustomModelAndFlags() throws {
        var elevenLabs = ElevenLabsSettings(
            batchModelID: "scribe_v3",
            customBatchModelID: "scribe_v4",
            removeFillerWords: true,
            usePersonalDictionaryAsKeyterms: true,
            speakerDiarizationInNotetaker: true
        )
        elevenLabs.region = .india
        let request = ElevenLabsProtocol.makeBatchRequest(
            settings: elevenLabs,
            apiKey: "xi-test",
            fileData: Data("audio".utf8),
            fileName: "clip.m4a",
            mimeType: "audio/m4a",
            languageCode: "en-US",
            diarize: true,
            keyterms: ["FlowVoice"],
            boundary: "TestBoundary"
        )
        XCTAssertEqual(request.url?.absoluteString, "https://api.in.residency.elevenlabs.io/v1/speech-to-text")
        XCTAssertEqual(request.value(forHTTPHeaderField: "xi-api-key"), "xi-test")
        let body = String(data: request.httpBody ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(body.contains("name=\"model_id\""))
        XCTAssertTrue(body.contains("scribe_v4"))
        XCTAssertFalse(body.contains("scribe_v3\r\n"))
        XCTAssertTrue(body.contains("name=\"no_verbatim\""))
        XCTAssertTrue(body.contains("name=\"diarize\""))
        XCTAssertTrue(body.contains("FlowVoice"))
        XCTAssertTrue(body.contains("filename=\"clip.m4a\""))
        XCTAssertTrue(body.contains("language_code"))
        XCTAssertTrue(body.contains("en"))
    }

    func testBatchResponseAndDiarizationParsing() throws {
        let json = """
        {
          "language_code": "en",
          "language_probability": 0.98,
          "text": "Hello there. Hi.",
          "words": [
            {"text": "Hello", "start": 0.0, "end": 0.4, "type": "word", "speaker_id": "speaker_0"},
            {"text": " ", "start": 0.4, "end": 0.4, "type": "spacing", "speaker_id": "speaker_0"},
            {"text": "there.", "start": 0.4, "end": 0.8, "type": "word", "speaker_id": "speaker_0"},
            {"text": "Hi.", "start": 1.0, "end": 1.3, "type": "word", "speaker_id": "speaker_1"}
          ]
        }
        """.data(using: .utf8)!
        let result = try ElevenLabsProtocol.parseBatchResponse(json)
        XCTAssertEqual(result.text, "Hello there. Hi.")
        XCTAssertEqual(result.engine, .cloud)
        XCTAssertEqual(result.providerName, "ElevenLabs")
        XCTAssertEqual(result.segments.count, 2)
        XCTAssertEqual(result.segments[0].speakerLabel, "Speaker 1")
        XCTAssertEqual(result.segments[1].speakerLabel, "Speaker 2")
        XCTAssertTrue(result.segments[0].text.contains("Hello"))
        XCTAssertEqual(result.segments[1].text, "Hi.")
    }

    func testRealtimeURLUsesSelectedModelAndManualCommit() {
        let settings = ElevenLabsSettings(
            region: .unitedStates,
            keyboardMode: .realtime,
            realtimeModelID: "scribe_v3_live",
            customRealtimeModelID: "scribe_v4_live",
            removeFillerWords: true,
            usePersonalDictionaryAsKeyterms: true
        )
        let url = ElevenLabsProtocol.realtimeURL(
            settings: settings,
            languageCode: "en-US",
            keyterms: ["FlowVoice"]
        )
        let value = url.absoluteString
        XCTAssertTrue(value.hasPrefix("wss://api.us.elevenlabs.io/v1/speech-to-text/realtime?"))
        XCTAssertTrue(value.contains("model_id=scribe_v4_live"))
        XCTAssertTrue(value.contains("audio_format=pcm_16000"))
        XCTAssertTrue(value.contains("commit_strategy=manual"))
        XCTAssertTrue(value.contains("no_verbatim=true"))
        XCTAssertTrue(value.contains("keyterms=FlowVoice"))
        XCTAssertFalse(value.contains("scribe_v3_live"))
    }

    func testRealtimeChunkAndCommitEncoding() throws {
        let pcm = Data([0x00, 0x01, 0x02, 0x03])
        let chunk = ElevenLabsProtocol.audioChunkMessage(pcm: pcm, commit: false)
        let chunkObject = try JSONSerialization.jsonObject(with: Data(chunk.utf8)) as? [String: Any]
        XCTAssertEqual(chunkObject?["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(chunkObject?["commit"] as? Bool, false)
        XCTAssertEqual(chunkObject?["sample_rate"] as? Int, 16000)
        XCTAssertEqual(chunkObject?["audio_base_64"] as? String, pcm.base64EncodedString())

        let commit = ElevenLabsProtocol.commitMessage()
        let commitObject = try JSONSerialization.jsonObject(with: Data(commit.utf8)) as? [String: Any]
        XCTAssertEqual(commitObject?["message_type"] as? String, "input_audio_chunk")
        XCTAssertEqual(commitObject?["commit"] as? Bool, true)
        XCTAssertEqual(commitObject?["sample_rate"] as? Int, 16000)
    }

    func testRealtimeTranscriptParsing() throws {
        let partial = try ElevenLabsProtocol.parseRealtimeEvent(from: #"{"message_type":"partial_transcript","text":"hello wor"}"#)
        XCTAssertTrue(partial.isPartial)
        XCTAssertEqual(partial.text, "hello wor")

        let committed = try ElevenLabsProtocol.parseRealtimeEvent(from: #"{"message_type":"committed_transcript","text":"Hello how are you"}"#)
        XCTAssertTrue(committed.isCommitted)
        XCTAssertEqual(committed.text, "Hello how are you")

        let error = try ElevenLabsProtocol.parseRealtimeEvent(from: #"{"message_type":"auth_error","error":"invalid key"}"#)
        XCTAssertTrue(error.isError)
        XCTAssertEqual(error.error, "invalid key")
    }

    func testModelsResponseFiltersScribeIDs() throws {
        let json = """
        [
          {"model_id":"eleven_flash_v2_5","can_do_text_to_speech":true},
          {"model_id":"scribe_v3","name":"Scribe v3"},
          {"model_id":"custom_stt","can_do_speech_to_text":true}
        ]
        """.data(using: .utf8)!
        let models = try ElevenLabsProtocol.parseModelsResponse(json)
        let ids = ElevenLabsModelCatalog.discoveredSpeechToTextIDs(from: models)
        XCTAssertEqual(ids, ["scribe_v3", "custom_stt"])
    }
}
