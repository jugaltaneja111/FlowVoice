import Foundation

#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AppleFoundationAvailability: String, Sendable {
    case available
    case unsupportedOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unavailable
}

/// On-device Apple Foundation Models cleanup, adapted from OpenWhispr's
/// DirectAppleCleanup / AppleLLMModule pattern. Falls back to the caller when
/// Apple Intelligence is missing.
public enum AppleFoundationCleanup {
    public static var availability: AppleFoundationAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *) {
            return currentAvailability()
        }
        return .unsupportedOS
        #else
        return .unsupportedOS
        #endif
    }

    public static var isAvailable: Bool {
        availability == .available
    }

    public static var statusLabel: String {
        switch availability {
        case .available: return "Apple Intelligence ready"
        case .unsupportedOS: return "Requires iOS 26+"
        case .deviceNotEligible: return "Device not eligible"
        case .appleIntelligenceNotEnabled: return "Apple Intelligence off"
        case .modelNotReady: return "Model still downloading"
        case .unavailable: return "Unavailable"
        }
    }

    #if canImport(FoundationModels)
    @available(iOS 26.0, macOS 26.0, *)
    private static func currentAvailability() -> AppleFoundationAvailability {
        switch SystemLanguageModel.default.availability {
        case .available:
            return .available
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return .deviceNotEligible
            case .appleIntelligenceNotEnabled:
                return .appleIntelligenceNotEnabled
            case .modelNotReady:
                return .modelNotReady
            @unknown default:
                return .unavailable
            }
        @unknown default:
            return .unavailable
        }
    }
    #endif
}

public struct AppleFoundationCleanupProvider: TextCleanupProvider {
    public var name: String { "Apple Foundation Models" }
    public var engine: AIEngineKind { .onDevice }
    private let local = LocalCleanupEngine()

    public init() {}

    public func cleanup(_ request: CleanupRequest) async throws -> CleanupResult {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, macOS 26.0, *), AppleFoundationCleanup.isAvailable {
            do {
                let tone = request.context.impliedTone ?? request.tone
                let base = CleanupPromptBuilder.instructions(for: request, tone: tone)
        let extra = request.localInstructions.isEmpty ? "" : "\nWriting preferences for style only. Preserve facts and meaning.\n" + request.localInstructions
        let session = LanguageModelSession(instructions: base + extra)
                let response = try await session.respond(to: CleanupPromptBuilder.userPrompt(request.rawText))
                let candidate = DirectAppleCleanup.validatedOutput(rawText: request.rawText, candidate: response.content)
                    ?? response.content
                var post = local.deterministicPostPass(candidate, request: request)
                post.engine = .onDevice
                let styled = local.cleanup(
                    CleanupRequest(
                        rawText: post.text,
                        tone: request.tone,
                        context: request.context,
                        dictionary: request.dictionary,
                        snippets: request.snippets,
                        languageCode: request.languageCode
                    )
                )
                return CleanupResult(text: styled.text, engine: .onDevice, expandedSnippetIDs: styled.expandedSnippetIDs)
            } catch {
                return local.cleanup(request)
            }
        }
        #endif
        return local.cleanup(request)
    }
}

/// Prompt, budget, and output-validation helpers adapted from OpenWhispr DirectAppleCleanup.swift.
enum DirectAppleCleanup {
    static func validatedOutput(rawText: String, candidate: String) -> String? {
        var cleaned = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned = stripTranscriptTags(cleaned)
        guard !cleaned.isEmpty else { return nil }
        let rawWords = rawText.split { $0.isWhitespace }.count
        let outputWords = cleaned.split { $0.isWhitespace }.count
        if outputWords > 8, Double(outputWords) > Double(max(rawWords, 1)) * 1.5 {
            return nil
        }
        return cleaned
    }

    private static func stripTranscriptTags(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        guard lower.hasPrefix("<transcript>"), lower.hasSuffix("</transcript>") else {
            return trimmed
        }
        let start = trimmed.index(trimmed.startIndex, offsetBy: "<transcript>".count)
        let end = trimmed.index(trimmed.endIndex, offsetBy: -"</transcript>".count)
        guard start <= end else { return trimmed }
        return String(trimmed[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
