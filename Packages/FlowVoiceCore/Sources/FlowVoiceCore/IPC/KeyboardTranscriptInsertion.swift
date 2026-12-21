import Foundation

/// Keyboard dictation inserts the host field only once, with the final cleaned transcript.
/// Partial speech results stay inside the keyboard canvas and never mutate Notes / Messages.
public enum KeyboardTranscriptInsertion {
    public struct Decision: Equatable, Sendable {
        public var shouldInsert: Bool
        public var text: String
        public var sessionID: UUID

        public init(shouldInsert: Bool, text: String, sessionID: UUID) {
            self.shouldInsert = shouldInsert
            self.text = text
            self.sessionID = sessionID
        }
    }

    /// Returns a decision only when the snapshot is a completed, non-empty final transcript
    /// that has not already been inserted for this session.
    public static func decide(
        snapshot: DictationSessionSnapshot,
        lastInsertedSession: UUID?,
        documentContextBeforeInput: String?
    ) -> Decision {
        if snapshot.phase == .completed, WritingPlan.isFormatting(snapshot.finalText) {
            return Decision(shouldInsert: lastInsertedSession != snapshot.sessionID,
                            text: snapshot.finalText, sessionID: snapshot.sessionID)
        }
        let text = snapshot.finalText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard snapshot.phase == .completed, !text.isEmpty else {
            return Decision(shouldInsert: false, text: "", sessionID: snapshot.sessionID)
        }
        if lastInsertedSession == snapshot.sessionID {
            return Decision(shouldInsert: false, text: text, sessionID: snapshot.sessionID)
        }
        let insertion = needsLeadingSpace(before: documentContextBeforeInput) ? " \(text)" : text
        return Decision(shouldInsert: true, text: insertion, sessionID: snapshot.sessionID)
    }

    public static func needsLeadingSpace(before: String?) -> Bool {
        guard let before, let last = before.last else { return false }
        return !last.isWhitespace && !last.isNewline
    }

    /// Live preview belongs in the keyboard canvas. Status placeholders are not preview text.
    public static func livePreview(from snapshot: DictationSessionSnapshot) -> String? {
        guard snapshot.phase == .recording || snapshot.phase == .processing else { return nil }
        let preview = snapshot.partialText.trimmingCharacters(in: .whitespacesAndNewlines)
        let placeholders: Set<String> = [
            "Listening",
            "Cleaning up...",
            "Opening FlowVoice to start background audio..."
        ]
        guard !preview.isEmpty, !placeholders.contains(preview) else { return nil }
        return preview
    }

    /// Prefer the final recognizer string; otherwise keep the latest complete partial.
    public static func finalizedTranscript(finalText: String?, latestPartial: String?) -> String {
        let final = finalText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !final.isEmpty { return final }
        return latestPartial?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}
