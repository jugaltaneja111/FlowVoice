import Foundation
import Speech
import FlowVoiceCore

enum KeyboardSpeechTranscriber {
    static func transcribe(fileURL: URL, languageCode: String, hints: [String]) async throws -> String {
        let authorized = await requestAuthorization()
        guard authorized else {
            throw FlowVoiceAIError.onDeviceUnavailable("Speech recognition permission was denied.")
        }
        let resolved = LanguageCatalog.sanitizedLanguageCode(languageCode)
        guard let recognizer = makeRecognizer(for: resolved), recognizer.isAvailable else {
            throw FlowVoiceAIError.onDeviceUnavailable("Speech recognition is unavailable for \(resolved).")
        }

        let request = SFSpeechURLRecognitionRequest(url: fileURL)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
        if !hints.isEmpty {
            request.contextualStrings = hints
        }

        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let error {
                    finished = true
                    continuation.resume(throwing: error)
                    return
                }
                guard let result, result.isFinal else { return }
                finished = true
                continuation.resume(returning: result.bestTranscription.formattedString)
            }
        }
    }

    private static func requestAuthorization() async -> Bool {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return true
        case .denied, .restricted:
            return false
        case .notDetermined:
            return await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { status in
                    continuation.resume(returning: status == .authorized)
                }
            }
        @unknown default:
            return false
        }
    }

    private static func makeRecognizer(for languageCode: String) -> SFSpeechRecognizer? {
        if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: languageCode)) {
            return recognizer
        }
        let language = languageCode.split(separator: "-").first.map(String.init) ?? languageCode
        return SFSpeechRecognizer(locale: Locale(identifier: language))
    }
}
