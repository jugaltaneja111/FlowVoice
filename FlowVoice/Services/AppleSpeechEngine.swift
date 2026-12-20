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

        let resolved = LanguageCatalog.sanitizedLanguageCode(languageCode)
        guard let recognizer = Self.makeRecognizer(for: resolved) else {
            throw FlowVoiceAIError.onDeviceUnavailable("No speech recognizer is available for \(resolved).")
        }
        guard recognizer.isAvailable else {
            throw FlowVoiceAIError.onDeviceUnavailable("Speech recognition is temporarily unavailable.")
        }

        let preferOnDevice = requiresOnDevice && recognizer.supportsOnDeviceRecognition
        do {
            return try await recognize(
                recognizer: recognizer,
                audioFileURL: audioFileURL,
                languageCode: resolved,
                hints: hints,
                requiresOnDevice: preferOnDevice
            )
        } catch {
            if preferOnDevice {
                return try await recognize(
                    recognizer: recognizer,
                    audioFileURL: audioFileURL,
                    languageCode: resolved,
                    hints: hints,
                    requiresOnDevice: false
                )
            }
            throw error
        }
    }

    private func recognize(
        recognizer: SFSpeechRecognizer,
        audioFileURL: URL,
        languageCode: String,
        hints: [String],
        requiresOnDevice: Bool
    ) async throws -> TranscriptionResult {
        let request = SFSpeechURLRecognitionRequest(url: audioFileURL)
        request.shouldReportPartialResults = false
        request.requiresOnDeviceRecognition = requiresOnDevice
        if !hints.isEmpty {
            request.contextualStrings = hints
        }

        return try await withThrowingTaskGroup(of: TranscriptionResult.self) { group in
            group.addTask {
                try await self.runRecognition(recognizer: recognizer, request: request, languageCode: languageCode)
            }
            group.addTask {
                try await Task.sleep(nanoseconds: 45_000_000_000)
                throw FlowVoiceAIError.providerFailed("Speech recognition timed out.")
            }
            let result = try await group.next()!
            group.cancelAll()
            return result
        }
    }

    private func runRecognition(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechURLRecognitionRequest,
        languageCode: String
    ) async throws -> TranscriptionResult {
        try await withCheckedThrowingContinuation { continuation in
            let gate = RecognitionGate()
            recognizer.recognitionTask(with: request) { result, error in
                if let error {
                    gate.finish {
                        continuation.resume(throwing: FlowVoiceAIError.providerFailed(error.localizedDescription))
                    }
                    return
                }
                guard let result, result.isFinal else { return }
                let text = result.bestTranscription.formattedString.trimmingCharacters(in: .whitespacesAndNewlines)
                if text.isEmpty {
                    gate.finish {
                        continuation.resume(throwing: FlowVoiceAIError.emptyTranscript)
                    }
                    return
                }
                let segments = result.bestTranscription.segments.map { segment in
                    TranscriptionSegmentResult(
                        text: segment.substring,
                        startTime: segment.timestamp,
                        endTime: segment.timestamp + segment.duration
                    )
                }
                gate.finish {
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
    }

    private func requestAuthorization() async -> Bool {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current == .authorized { return true }
        if current == .denied || current == .restricted { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    private static func makeRecognizer(for languageCode: String) -> SFSpeechRecognizer? {
        let normalized = languageCode.replacingOccurrences(of: "_", with: "-")
        if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: normalized)), recognizer.isAvailable {
            return recognizer
        }
        let prefix = normalized.split(separator: "-").first.map(String.init)?.lowercased() ?? normalized.lowercased()
        for locale in SFSpeechRecognizer.supportedLocales() {
            let identifier = locale.identifier.replacingOccurrences(of: "_", with: "-").lowercased()
            if identifier == normalized.lowercased() || identifier.hasPrefix(prefix + "-") || identifier == prefix {
                if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable {
                    return recognizer
                }
            }
        }
        return SFSpeechRecognizer()
    }
}

private final class RecognitionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false

    func finish(_ body: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard !finished else { return }
        finished = true
        body()
    }
}
