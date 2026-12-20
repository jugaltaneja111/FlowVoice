import Foundation
import Speech
import FlowVoiceCore

final class AppleSpeechEngine: OnDeviceSpeechEngine, @unchecked Sendable {
    func transcribe(
        audioFileURL: URL,
        languageCode: String,
        hints: [String],
        requiresOnDevice: Bool
    ) async throws -> TranscriptionResult {
        let authorized = await requestAuthorization()
        guard authorized else {
            throw FlowVoiceAIError.onDeviceUnavailable("Speech recognition permission was denied.")
        }

        let locale = Locale(identifier: languageCode)
        guard let recognizer = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer() else {
            throw FlowVoiceAIError.onDeviceUnavailable("No speech recognizer is available for \(languageCode).")
        }
        guard recognizer.isAvailable else {
            throw FlowVoiceAIError.onDeviceUnavailable("Speech recognition is temporarily unavailable.")
        }

        let request = SFSpeechURLRecognitionRequest(url: audioFileURL)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = requiresOnDevice && recognizer.supportsOnDeviceRecognition
        if !hints.isEmpty {
            request.contextualStrings = hints
        }

        return try await withCheckedThrowingContinuation { continuation in
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                if finished { return }
                if let error {
                    finished = true
                    continuation.resume(throwing: FlowVoiceAIError.providerFailed(error.localizedDescription))
                    return
                }
                guard let result, result.isFinal else { return }
                finished = true
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    continuation.resume(throwing: FlowVoiceAIError.emptyTranscript)
                    return
                }
                let segments = result.bestTranscription.segments.map { segment in
                    TranscriptionSegmentResult(
                        text: segment.substring,
                        startTime: segment.timestamp,
                        endTime: segment.timestamp + segment.duration
                    )
                }
                continuation.resume(
                    returning: TranscriptionResult(
                        text: text,
                        languageCode: languageCode,
                        segments: segments,
                        engine: .onDevice,
                        providerName: "Apple Speech"
                    )
                )
            }
        }
    }

    private func requestAuthorization() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
}
