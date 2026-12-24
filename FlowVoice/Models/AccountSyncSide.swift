import Foundation
import SwiftData
import CryptoKit
import FlowVoiceCore

/// Keeps synced changes away while a screen that edits one item is open.
@MainActor final class SyncHold: ObservableObject {
    private static let open = NSHashTable<SyncHold>.weakObjects()
    static var any: Bool { !open.allObjects.isEmpty }
    init() { Self.open.add(self) }
}

struct OpenEditor: Error {}

private struct SyncedMeeting: Codable {
    let title: String, summary: String, takeaways: [String], language: String, duration: Double
    let segments: [TranscriptSegmentDTO], actions: [ActionItemDTO], highlights: [MeetingHighlightDTO]

    init(_ meeting: Meeting) {
        title = meeting.title; summary = meeting.summary; takeaways = meeting.takeaways
        language = meeting.languageCode; duration = meeting.durationSeconds
        // Stored relationships have no order, so sort them to keep unchanged meetings identical.
        segments = meeting.segments.map(\.dto).sorted { ($0.startTime, $0.id.uuidString) < ($1.startTime, $1.id.uuidString) }
        actions = meeting.actionItems.map(\.dto).sorted { $0.id.uuidString < $1.id.uuidString }
        highlights = meeting.highlights.map(\.dto).sorted { ($0.timestamp, $0.id.uuidString) < ($1.timestamp, $1.id.uuidString) }
    }
    var plainText: String {
        if summary.isEmpty, actions.isEmpty, segments.count == 1 { return segments[0].text }
        var parts = [title]
        if !summary.isEmpty { parts.append(summary) }
        if !takeaways.isEmpty { parts.append(takeaways.map { "• " + $0 }.joined(separator: "\n")) }
        if !actions.isEmpty { parts.append("Actions\n" + actions.map { "• " + $0.title }.joined(separator: "\n")) }
        parts.append(segments.map { $0.speakerLabel + ": " + $0.text }.joined(separator: "\n"))
        return parts.joined(separator: "\n\n")
    }
}

/// What this iPhone shares with the account, and how changes from the account are stored here.
@MainActor final class PhoneSyncSide: SyncSide {
    private let model: AppModel, context: ModelContext, cipher: SyncCipher, stateFile: URL
    var patience: TimeInterval = 40

    init(model: AppModel, context: ModelContext, cipher: SyncCipher, stateFile: URL) {
        self.model = model; self.context = context; self.cipher = cipher; self.stateFile = stateFile
    }

    private static let keys = ["key/elevenlabs": KeychainAccount.elevenLabsAPIKey, "key/openai": KeychainAccount.openAIAPIKey,
                               "key/groq": KeychainAccount.groqAPIKey, "key/custom": KeychainAccount.customAPIKey]
    private static let settings = ["set/style", "set/instructions", "set/region", "set/model", "set/openaimodel", "set/groqmodel", "set/customurl", "set/custommodel", "set/fillers", "set/commands", "set/englishletters"]

    /// The first word changes when new settings are added, so an updated iPhone reads the account again.
    var kinds: String { "v3 key set dict snip note meet" + (KeyboardHistoryInbox.enabled ? " hist" : "") }
    func handles(_ id: String) -> Bool {
        let kind = String(id.prefix { $0 != "/" })
        switch kind {
        case "key": return Self.keys[id] != nil
        case "set": return Self.settings.contains(id)
        default: return kinds.split(separator: " ").dropFirst().contains { $0 == kind }
        }
    }

    // MARK: State. It holds the last agreed values, so it is encrypted like everything else.
    static func loadState(_ file: URL, _ cipher: SyncCipher) throws -> SyncState {
        let fields = try cipher.open("vault/state", String(contentsOf: file, encoding: .utf8))
        return try JSONDecoder().decode(SyncState.self, from: Data((fields["state"] ?? "").utf8))
    }
    func save(_ state: SyncState) throws {
        let text = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
        try FileManager.default.createDirectory(at: stateFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(cipher.seal("vault/state", ["state": text]).utf8).write(to: stateFile, options: [.atomic, .completeFileProtection])
    }
    func commit(_ changes: () throws -> Void) throws {
        try context.save()
        do { try changes(); try context.save() } catch { context.rollback(); throw error }
        model.saveSettings()
        model.publishPersonalizationCache()
    }
    func ready() async throws {
        let limit = Date().addingTimeInterval(patience)
        while SyncHold.any || !model.processingIDs.isEmpty {
            guard Date() < limit else { throw OpenEditor() }
            try await Task.sleep(nanoseconds: 300_000_000)
        }
    }

    // MARK: Reading
    private func setting(_ id: String, _ all: FlowVoiceSettings) -> String {
        switch id {
        case "set/style": return all.writingMode.rawValue
        case "set/instructions": return all.writingInstructions
        case "set/region": return all.elevenLabs.region.displayName
        case "set/model": return all.elevenLabs.resolvedBatchModelID
        case "set/openaimodel": return all.openAI.chatModel
        case "set/groqmodel": return all.groq.chatModel
        case "set/customurl": return all.custom.baseURL
        case "set/custommodel": return all.custom.chatModel
        case "set/englishletters": return all.englishLetters ? "yes" : "no"
        case "set/fillers": return all.elevenLabs.removeFillerWords ? "yes" : "no"
        default: return all.voiceCommands ? "yes" : "no"
        }
    }
    private static func created(_ date: Date) -> String { String(Int64((date.timeIntervalSince1970 * 1000).rounded())) }
    private static func tidy(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private static func forms(_ entry: DictionaryEntry) -> [String] {
        let forms = entry.spokenForms.map(tidy).filter { !$0.isEmpty }
        return forms.isEmpty ? [tidy(entry.term)] : forms
    }
    /// The example FlowVoice adds on first launch is not the person's own text.
    private static func isSample(_ snippet: VoiceSnippet) -> Bool {
        snippet.triggerPhrase == "my email" && snippet.templateText == "hello@example.com"
    }
    private func dictionary() throws -> [DictionaryEntry] {
        try context.fetch(FetchDescriptor<DictionaryEntry>()).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }
    private func snippets() throws -> [VoiceSnippet] {
        try context.fetch(FetchDescriptor<VoiceSnippet>()).sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }

    func read(known: (String) -> Bool) throws -> [String: SyncFields] {
        var items: [String: SyncFields] = [:]
        for (id, account) in Self.keys {
            if let key = try model.secrets.get(account: account), !key.isEmpty { items[id] = ["value": key] }
        }
        // A setting never changed anywhere is not an item, so a new device never replaces choices made elsewhere.
        for id in Self.settings {
            let value = setting(id, model.settings)
            if value != setting(id, .default) || known(id) { items[id] = ["value": value] }
        }
        for entry in try dictionary() where !Self.tidy(entry.term).isEmpty {
            for spoken in Self.forms(entry) {
                let id = cipher.name("dict", spoken)
                if items[id] == nil { items[id] = ["spoken": spoken, "term": Self.tidy(entry.term)] }
            }
        }
        for snippet in try snippets() where !Self.isSample(snippet) {
            let trigger = Self.tidy(snippet.triggerPhrase), text = Self.tidy(snippet.templateText)
            let id = cipher.name("snip", trigger)
            if !trigger.isEmpty, !text.isEmpty, items[id] == nil { items[id] = ["trigger": trigger, "text": text] }
        }
        for note in try context.fetch(FetchDescriptor<QuickNote>()) {
            items["note/" + note.id.uuidString.lowercased()] = ["text": note.cleanedText, "raw": note.rawText, "title": note.title,
                "created": Self.created(note.createdAt), "duration": String(note.durationSeconds)]
        }
        for meeting in try context.fetch(FetchDescriptor<Meeting>()) {
            let id = "meet/" + meeting.id.uuidString.lowercased()
            if meeting.segments.isEmpty || model.processingIDs.contains(meeting.id) {
                // Still being prepared. Missing here must not read as deleted.
                if known(id) { throw SyncProblem.busy }
                continue
            }
            let detail = SyncedMeeting(meeting)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            items[id] = ["text": detail.plainText, "created": Self.created(meeting.createdAt),
                         "detail": String(decoding: try encoder.encode(detail), as: UTF8.self)]
        }
        if KeyboardHistoryInbox.enabled {
            for record in try context.fetch(FetchDescriptor<DictationRecord>()) {
                let id = "hist/" + record.id.uuidString.lowercased()
                items[id] = ["text": record.cleanedText, "raw": record.rawText,
                    "created": Self.created(record.createdAt), "language": record.languageCode, "tone": record.toneRaw,
                    "engine": record.engineRaw]
                // Left out when unknown, so it never replaces a length another device has.
                if record.durationSeconds > 0 { items[id]?["duration"] = String(record.durationSeconds) }
            }
        }
        return items
    }

    // MARK: Writing
    func apply(_ id: String, _ fields: SyncFields?) throws {
        if let account = Self.keys[id] {
            let key = Self.tidy(fields?["value"] ?? "")
            if key.isEmpty { try model.secrets.delete(account: account) } else { try model.secrets.set(key, account: account) }
            if id == "key/elevenlabs" {
                AppGroupConstants.sharedDefaults.set(!key.isEmpty, forKey: "scribe.appHasKey")
                AppGroupConstants.sharedDefaults.removeObject(forKey: "keyboard.lastKeyCheck")
            }
            return
        }
        switch id.prefix(while: { $0 != "/" }) {
        case "set": applySetting(id, fields?["value"] ?? setting(id, .default))
        case "dict": try applyWord(id, fields)
        case "snip": try applySnippet(id, fields)
        case "note": try applyNote(id, fields)
        case "meet": try applyMeeting(id, fields)
        case "hist": try applyRecord(id, fields)
        default: break
        }
    }
    private func applySetting(_ id: String, _ value: String) {
        switch id {
        case "set/style": if let mode = WritingMode(rawValue: value) { model.settings.writingMode = mode }
        case "set/instructions": model.settings.writingInstructions = value
        case "set/region":
            if let region = ElevenLabsRegion.allCases.first(where: { $0.displayName == value }) { model.settings.elevenLabs.region = region }
        case "set/model":
            guard !value.isEmpty else { return }
            let listed = ElevenLabsModelCatalog.batchPresets.contains(value)
            if listed { model.settings.elevenLabs.batchModelID = value }
            model.settings.elevenLabs.customBatchModelID = listed ? "" : value
        case "set/openaimodel": if !value.isEmpty { model.settings.openAI.chatModel = CloudEndpointConfig.current(value) }
        case "set/groqmodel": if !value.isEmpty { model.settings.groq.chatModel = CloudEndpointConfig.current(value) }
        case "set/customurl": model.settings.custom.baseURL = value
        case "set/custommodel": model.settings.custom.chatModel = value
        case "set/fillers": model.settings.elevenLabs.removeFillerWords = value == "yes"
        case "set/englishletters": model.settings.englishLetters = value == "yes"
        case "set/commands": model.settings.voiceCommands = value == "yes"
        default: break
        }
    }
    private func applyWord(_ id: String, _ fields: SyncFields?) throws {
        let entries = try dictionary()
        let spoken = Self.tidy(fields?["spoken"] ?? ""), term = Self.tidy(fields?["term"] ?? "")
        if fields != nil, spoken.isEmpty || term.isEmpty || cipher.name("dict", spoken) != id { return }
        // One entry here can hold several spoken forms. Each form is its own item in the account.
        for entry in entries {
            let forms = Self.forms(entry)
            let left = forms.filter { cipher.name("dict", $0) != id }
            guard left.count != forms.count else { continue }
            if fields != nil, Self.tidy(entry.term) == term { return }
            if left.isEmpty { context.delete(entry) } else { entry.spokenForms = left }
        }
        guard fields != nil else { return }
        if let entry = entries.first(where: { !$0.isDeleted && Self.tidy($0.term) == term }) {
            entry.spokenForms = Self.forms(entry) + [spoken]
        } else {
            context.insert(DictionaryEntry(term: term, spokenForms: [spoken]))
        }
    }
    private func applySnippet(_ id: String, _ fields: SyncFields?) throws {
        let matches = try snippets().filter { cipher.name("snip", $0.triggerPhrase) == id }
        guard let fields else { matches.forEach(context.delete); return }
        let trigger = Self.tidy(fields["trigger"] ?? ""), text = Self.tidy(fields["text"] ?? "")
        guard !trigger.isEmpty, !text.isEmpty, cipher.name("snip", trigger) == id else { return }
        if let snippet = matches.first { snippet.templateText = text }
        else { context.insert(VoiceSnippet(triggerPhrase: trigger, templateText: text)) }
    }
    private static func identity(_ id: String) -> UUID? { UUID(uuidString: String(id.drop { $0 != "/" }.dropFirst())) }
    private static func date(_ fields: SyncFields) -> Date {
        guard let ms = Double(fields["created"] ?? ""), ms >= 0, ms < 4_102_444_800_000 else { return Date() }
        return Date(timeIntervalSince1970: ms / 1000)
    }
    private static func seconds(_ fields: SyncFields) -> Double {
        guard let value = Double(fields["duration"] ?? ""), value.isFinite, value >= 0 else { return 0 }
        return value
    }
    private static func title(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "Note"
        return line.count > 48 ? line.prefix(48) + "…" : line
    }

    private func applyNote(_ id: String, _ fields: SyncFields?) throws {
        guard let uuid = Self.identity(id) else { return }
        let existing = try context.fetch(FetchDescriptor<QuickNote>(predicate: #Predicate { $0.id == uuid })).first
        guard let fields else { if let existing { context.delete(existing) }; return }
        guard let text = fields["text"], !text.isEmpty || existing != nil else { return }
        if let existing {
            existing.cleanedText = text
            if let raw = fields["raw"], !raw.isEmpty { existing.rawText = raw }
            if let title = fields["title"] { existing.title = title }
        } else {
            let raw = fields["raw"] ?? ""
            context.insert(QuickNote(id: uuid, title: fields["title"] ?? Self.title(text), rawText: raw.isEmpty ? text : raw,
                                     cleanedText: text, createdAt: Self.date(fields), durationSeconds: Self.seconds(fields)))
        }
    }
    private func applyRecord(_ id: String, _ fields: SyncFields?) throws {
        guard let uuid = Self.identity(id) else { return }
        let existing = try context.fetch(FetchDescriptor<DictationRecord>(predicate: #Predicate { $0.id == uuid })).first
        guard let fields else { if let existing { context.delete(existing) }; return }
        guard let text = fields["text"], !text.isEmpty else { return }
        let words = text.split { $0.isWhitespace }.count
        if let existing {
            existing.cleanedText = text
            existing.wordCount = words
            if Self.seconds(fields) > 0 { existing.durationSeconds = Self.seconds(fields) }
            if let raw = fields["raw"], !raw.isEmpty { existing.rawText = raw }
        } else {
            let raw = fields["raw"] ?? ""
            context.insert(DictationRecord(id: uuid, rawText: raw.isEmpty ? text : raw, cleanedText: text,
                languageCode: fields["language"] ?? LanguageCatalog.defaultLanguageCode, tone: ToneStyle(rawValue: fields["tone"] ?? "") ?? .casual,
                engine: AIEngineKind(rawValue: fields["engine"] ?? "") ?? .onDevice, durationSeconds: Self.seconds(fields),
                wordCount: words, createdAt: Self.date(fields)))
        }
    }
    private func applyMeeting(_ id: String, _ fields: SyncFields?) throws {
        guard let uuid = Self.identity(id) else { return }
        let existing = try context.fetch(FetchDescriptor<Meeting>(predicate: #Predicate { $0.id == uuid })).first
        guard let fields else {
            // The recording file stays in Settings, Backup, where unused recordings can be removed.
            if let existing { context.delete(existing) }
            return
        }
        guard let data = fields["detail"]?.data(using: .utf8), let detail = try? JSONDecoder().decode(SyncedMeeting.self, from: data) else {
            // Notes from Windows are plain text.
            guard existing == nil, let text = fields["text"], !text.isEmpty else { return }
            let meeting = Meeting(id: uuid, title: Self.title(text), createdAt: Self.date(fields), processingState: "Transcript from another device")
            context.insert(meeting)
            meeting.segments.append(TranscriptSegment(speakerLabel: "Transcript", text: text, startTime: 0, endTime: 0))
            return
        }
        let meeting = existing ?? Meeting(id: uuid, title: detail.title, createdAt: Self.date(fields))
        if existing == nil {
            context.insert(meeting)
            meeting.durationSeconds = detail.duration
            meeting.languageCode = detail.language
        }
        meeting.title = detail.title
        meeting.summary = detail.summary
        meeting.takeaways = detail.takeaways
        if !detail.summary.isEmpty { if !meeting.processingState.hasPrefix("ready") { meeting.processingState = "ready · synced" } }
        else if existing == nil { meeting.processingState = "Transcript from another device" }

        for old in meeting.segments where !detail.segments.contains(where: { $0.id == old.id }) { context.delete(old) }
        for new in detail.segments {
            if let old = meeting.segments.first(where: { $0.id == new.id }) { old.speakerLabel = new.speakerLabel; old.text = new.text }
            else { meeting.segments.append(TranscriptSegment(id: new.id, speakerLabel: new.speakerLabel, text: new.text, startTime: new.startTime, endTime: new.endTime)) }
        }
        for old in meeting.actionItems where !detail.actions.contains(where: { $0.id == old.id }) { context.delete(old) }
        for new in detail.actions {
            if let old = meeting.actionItems.first(where: { $0.id == new.id }) {
                old.title = new.title; old.owner = new.owner; old.dueDate = new.dueDate; old.isCompleted = new.isCompleted
            } else {
                meeting.actionItems.append(ActionItem(id: new.id, title: new.title, owner: new.owner, dueDate: new.dueDate,
                                                      isCompleted: new.isCompleted, sourceExcerpt: new.sourceExcerpt))
            }
        }
        for old in meeting.highlights where !detail.highlights.contains(where: { $0.id == old.id }) { context.delete(old) }
        for new in detail.highlights {
            if let old = meeting.highlights.first(where: { $0.id == new.id }) { old.note = new.note }
            else { meeting.highlights.append(MeetingHighlight(id: new.id, timestamp: new.timestamp, note: new.note)) }
        }
    }
    func keepCopy(_ id: String, _ fields: SyncFields) throws {
        let text: String
        switch id.prefix(while: { $0 != "/" }) {
        case "dict": text = "Dictionary entry replaced by another device: \(fields["spoken"] ?? "") = \(fields["term"] ?? "")"
        case "snip": text = "Snippet replaced by another device: \(fields["trigger"] ?? "") = \(fields["text"] ?? "")"
        case "note", "meet", "hist": text = fields["text"] ?? ""
        default: return
        }
        if !text.isEmpty { context.insert(QuickNote(title: "Kept from this iPhone", rawText: text, cleanedText: text)) }
    }
}
