import Foundation
import Speech
import FlowVoiceCore

enum KeyboardSpeechTranscriber {
    /// After capture stops, wait for `isFinal` or the latest complete partial so a
    /// sentence such as "Hello how are you" is never cut off at the first word.
    static let finalizeTimeout: TimeInterval = 1.8
    static let hardTimeout: TimeInterval = 20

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
        request.shouldReportPartialResults = true
        guard recognizer.supportsOnDeviceRecognition else {
            throw FlowVoiceAIError.onDeviceUnavailable("Local speech is unavailable for this language.")
        }
        request.requiresOnDeviceRecognition = true
        if !hints.isEmpty {
            request.contextualStrings = hints
        }

        return try await withCheckedThrowingContinuation { continuation in
            let session = RecognitionSession(continuation: continuation)
            session.task = recognizer.recognitionTask(with: request) { result, error in
                session.handle(result: result, error: error)
            }
            // Long recordings need longer than a sentence does.
            let bytes = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
            session.scheduleTimeouts(limit: max(hardTimeout, Double(bytes ?? 0) / 32_000))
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

private final class RecognitionSession: @unchecked Sendable {
    private let lock = NSLock()
    private var finished = false
    private var latest = ""
    private var lastUpdate = Date()
    private let continuation: CheckedContinuation<String, Error>
    var task: SFSpeechRecognitionTask?
    private var finalizeTimer: DispatchSourceTimer?
    private var hardTimer: DispatchSourceTimer?

    init(continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let text = result.bestTranscription.formattedString
            lock.lock()
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                latest = text
                lastUpdate = Date()
            }
            let isFinal = result.isFinal
            lock.unlock()
            if isFinal {
                finishSuccess()
                return
            }
        }
        if let error {
            lock.lock()
            let fallback = latest
            lock.unlock()
            if !fallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                finishSuccess()
            } else {
                finishFailure(error)
            }
        }
    }

    func scheduleTimeouts(limit: TimeInterval) {
        let finalize = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        finalize.schedule(deadline: .now() + KeyboardSpeechTranscriber.finalizeTimeout, repeating: 0.25)
        finalize.setEventHandler { [weak self] in
            self?.finalizeIfIdle()
        }
        finalize.resume()
        finalizeTimer = finalize

        let hard = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .userInitiated))
        hard.schedule(deadline: .now() + limit)
        hard.setEventHandler { [weak self] in
            self?.finishSuccessOrEmpty()
        }
        hard.resume()
        hardTimer = hard
    }

    private func finalizeIfIdle() {
        lock.lock()
        let idle = Date().timeIntervalSince(lastUpdate) >= KeyboardSpeechTranscriber.finalizeTimeout
        let hasText = !latest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        lock.unlock()
        if idle && hasText {
            finishSuccess()
        }
    }

    private func finishSuccess() {
        lock.lock()
        let text = KeyboardTranscriptInsertion.finalizedTranscript(finalText: latest, latestPartial: latest)
        lock.unlock()
        if text.isEmpty {
            finishFailure(FlowVoiceAIError.emptyTranscript)
        } else {
            finish(.success(text))
        }
    }

    private func finishSuccessOrEmpty() {
        lock.lock()
        let text = latest
        lock.unlock()
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            finishFailure(FlowVoiceAIError.onDeviceUnavailable("Speech recognition timed out."))
        } else {
            finishSuccess()
        }
    }

    private func finishFailure(_ error: Error) {
        finish(.failure(error))
    }

    private func finish(_ result: Result<String, Error>) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()
        finalizeTimer?.cancel()
        hardTimer?.cancel()
        task?.cancel()
        continuation.resume(with: result)
    }
}
