import SwiftUI
import SwiftData
import FlowVoiceCore
import CommonCrypto
import CryptoKit
import UniformTypeIdentifiers

// Stable value types isolate the archive format from SwiftData's store layout.
private struct MeetingRow: Codable {
    let id: UUID
    let title: String
    let createdAt: Date
    let durationSeconds: TimeInterval
    let audioFileName: String?
    let summary: String
    let takeaways: [String]
    let processingState: String
    let languageCode: String
    let segments: [TranscriptSegmentRow]
    let actionItems: [ActionItemRow]
    let highlights: [MeetingHighlightRow]

    init(_ source: Meeting) {
        id = source.id
        title = source.title
        createdAt = source.createdAt
        durationSeconds = source.durationSeconds
        audioFileName = source.audioFileName
        summary = source.summary
        takeaways = source.takeaways
        processingState = source.processingState
        languageCode = source.languageCode
        segments = source.segments.map(TranscriptSegmentRow.init)
        actionItems = source.actionItems.map(ActionItemRow.init)
        highlights = source.highlights.map(MeetingHighlightRow.init)
    }

    func make() -> Meeting {
        let item = Meeting(
            id: id,
            title: title,
            createdAt: createdAt,
            durationSeconds: durationSeconds,
            audioFileName: audioFileName,
            summary: summary,
            takeaways: takeaways,
            processingState: processingState,
            languageCode: languageCode
        )
        item.segments = segments.map { $0.make() }
        item.actionItems = actionItems.map { $0.make() }
        item.highlights = highlights.map { $0.make() }
        return item
    }
}

private struct TranscriptSegmentRow: Codable {
    let id: UUID
    let speakerLabel: String
    let text: String
    let startTime: TimeInterval
    let endTime: TimeInterval

    init(_ source: TranscriptSegment) {
        id = source.id
        speakerLabel = source.speakerLabel
        text = source.text
        startTime = source.startTime
        endTime = source.endTime
    }

    func make() -> TranscriptSegment {
        let item = TranscriptSegment(
            id: id,
            speakerLabel: speakerLabel,
            text: text,
            startTime: startTime,
            endTime: endTime
        )
        return item
    }
}

private struct ActionItemRow: Codable {
    let id: UUID
    let title: String
    let owner: String?
    let dueDate: Date?
    let isCompleted: Bool
    let sourceExcerpt: String

    init(_ source: ActionItem) {
        id = source.id
        title = source.title
        owner = source.owner
        dueDate = source.dueDate
        isCompleted = source.isCompleted
        sourceExcerpt = source.sourceExcerpt
    }

    func make() -> ActionItem {
        let item = ActionItem(
            id: id,
            title: title,
            owner: owner,
            dueDate: dueDate,
            isCompleted: isCompleted,
            sourceExcerpt: sourceExcerpt
        )
        return item
    }
}

private struct MeetingHighlightRow: Codable {
    let id: UUID
    let timestamp: TimeInterval
    let note: String

    init(_ source: MeetingHighlight) {
        id = source.id
        timestamp = source.timestamp
        note = source.note
    }

    func make() -> MeetingHighlight {
        let item = MeetingHighlight(
            id: id,
            timestamp: timestamp,
            note: note
        )
        return item
    }
}

private struct QuickNoteRow: Codable {
    let id: UUID
    let title: String
    let rawText: String
    let cleanedText: String
    let createdAt: Date
    let durationSeconds: TimeInterval

    init(_ source: QuickNote) {
        id = source.id
        title = source.title
        rawText = source.rawText
        cleanedText = source.cleanedText
        createdAt = source.createdAt
        durationSeconds = source.durationSeconds
    }

    func make() -> QuickNote {
        let item = QuickNote(
            id: id,
            title: title,
            rawText: rawText,
            cleanedText: cleanedText,
            createdAt: createdAt,
            durationSeconds: durationSeconds
        )
        return item
    }
}

private struct DictionaryEntryRow: Codable {
    let id: UUID
    let term: String
    let spokenForms: [String]
    let notes: String
    let createdAt: Date

    init(_ source: DictionaryEntry) {
        id = source.id
        term = source.term
        spokenForms = source.spokenForms
        notes = source.notes
        createdAt = source.createdAt
    }

    func make() -> DictionaryEntry {
        let item = DictionaryEntry(
            id: id,
            term: term,
            spokenForms: spokenForms,
            notes: notes,
            createdAt: createdAt
        )
        return item
    }
}

private struct VoiceSnippetRow: Codable {
    let id: UUID
    let triggerPhrase: String
    let templateText: String
    let createdAt: Date

    init(_ source: VoiceSnippet) {
        id = source.id
        triggerPhrase = source.triggerPhrase
        templateText = source.templateText
        createdAt = source.createdAt
    }

    func make() -> VoiceSnippet {
        let item = VoiceSnippet(
            id: id,
            triggerPhrase: triggerPhrase,
            templateText: templateText,
            createdAt: createdAt
        )
        return item
    }
}

private struct DictationRecordRow: Codable {
    let id: UUID
    let rawText: String
    let cleanedText: String
    let languageCode: String
    let toneRaw: String
    let engineRaw: String
    let durationSeconds: TimeInterval
    let wordCount: Int
    let createdAt: Date

    init(_ source: DictationRecord) {
        id = source.id
        rawText = source.rawText
        cleanedText = source.cleanedText
        languageCode = source.languageCode
        toneRaw = source.toneRaw
        engineRaw = source.engineRaw
        durationSeconds = source.durationSeconds
        wordCount = source.wordCount
        createdAt = source.createdAt
    }

    func make() -> DictationRecord {
        let item = DictationRecord(
            id: id,
            rawText: rawText,
            cleanedText: cleanedText,
            languageCode: languageCode,
            tone: ToneStyle(rawValue: toneRaw) ?? .casual,
            engine: AIEngineKind(rawValue: engineRaw) ?? .onDevice,
            durationSeconds: durationSeconds,
            wordCount: wordCount,
            createdAt: createdAt
        )
        return item
    }
}

private struct VoiceArchive: Codable {
    let version: Int
    let settings: FlowVoiceSettings
    let recordings: [UUID: Data]
    let meetingRows: [MeetingRow]
    let quickNoteRows: [QuickNoteRow]
    let dictionaryEntryRows: [DictionaryEntryRow]
    let voiceSnippetRows: [VoiceSnippetRow]
    let dictationRecordRows: [DictationRecordRow]

    var count: Int { meetingRows.count + quickNoteRows.count + dictionaryEntryRows.count + voiceSnippetRows.count + dictationRecordRows.count }

    @MainActor init(context: ModelContext, settings: FlowVoiceSettings, audio: Bool) throws {
        version = 1
        self.settings = settings
        meetingRows = try context.fetch(FetchDescriptor<Meeting>()).map(MeetingRow.init)
        quickNoteRows = try context.fetch(FetchDescriptor<QuickNote>()).map(QuickNoteRow.init)
        dictionaryEntryRows = try context.fetch(FetchDescriptor<DictionaryEntry>()).map(DictionaryEntryRow.init)
        voiceSnippetRows = try context.fetch(FetchDescriptor<VoiceSnippet>()).map(VoiceSnippetRow.init)
        dictationRecordRows = try context.fetch(FetchDescriptor<DictationRecord>()).map(DictationRecordRow.init)
        var files: [UUID: Data] = [:]
        if audio {
            var remaining = BackupCodec.limit
            for row in meetingRows {
                guard let name = row.audioFileName, name == (name as NSString).lastPathComponent else { continue }
                let url = AudioFileRecorder.directory.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) {
                    remaining -= try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? BackupCodec.limit
                    guard remaining > 0 else { throw CocoaError(.fileReadTooLarge) }
                    files[row.id] = try Data(contentsOf: url, options: .mappedIfSafe)
                }
            }
        }
        recordings = files
    }

    @MainActor func merge(into context: ModelContext) throws -> Int {
        try context.save()
        var added = 0
        var written: [URL] = []
        do {
            var meetingRowsIDs = Set(try context.fetch(FetchDescriptor<Meeting>()).map(\.id))
            for row in meetingRows where meetingRowsIDs.insert(row.id).inserted {
                let item = row.make()
                item.audioFileName = nil
                if let audio = recordings[row.id] {
                    let url = AudioFileRecorder.makeRecordingURL()
                    try audio.write(to: url, options: [.atomic, .completeFileProtection])
                    written.append(url)
                    item.audioFileName = url.lastPathComponent
                }
                context.insert(item)
                added += 1
            }
            var quickNoteRowsIDs = Set(try context.fetch(FetchDescriptor<QuickNote>()).map(\.id))
            for row in quickNoteRows where quickNoteRowsIDs.insert(row.id).inserted {
                let item = row.make()
                context.insert(item)
                added += 1
            }
            var dictionaryEntryRowsIDs = Set(try context.fetch(FetchDescriptor<DictionaryEntry>()).map(\.id))
            for row in dictionaryEntryRows where dictionaryEntryRowsIDs.insert(row.id).inserted {
                let item = row.make()
                context.insert(item)
                added += 1
            }
            var voiceSnippetRowsIDs = Set(try context.fetch(FetchDescriptor<VoiceSnippet>()).map(\.id))
            for row in voiceSnippetRows where voiceSnippetRowsIDs.insert(row.id).inserted {
                let item = row.make()
                context.insert(item)
                added += 1
            }
            var dictationRecordRowsIDs = Set(try context.fetch(FetchDescriptor<DictationRecord>()).map(\.id))
            for row in dictationRecordRows where dictationRecordRowsIDs.insert(row.id).inserted {
                let item = row.make()
                context.insert(item)
                added += 1
            }
            try context.save()
            return added
        } catch {
            context.rollback()
            for url in written { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }
}

private enum BackupCodec {
    static let header = Data("FLOWVOICE1".utf8)
    static let limit = 96 * 1024 * 1024

    static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = password.withCString { pointer in
            salt.withUnsafeBytes { buffer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pointer, password.utf8.count,
                    buffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
            }
        }
        guard result == kCCSuccess else { throw CocoaError(.fileWriteUnknown) }
        return SymmetricKey(data: Data(bytes))
    }

    static func encode(_ archive: VoiceArchive, password: String) throws -> Data {
        let salt = SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        let plain = try PropertyListEncoder().encode(archive)
        guard plain.count + 64 <= limit else { throw CocoaError(.fileReadTooLarge) }
        let key = try derive(password, salt: salt)
        guard let sealed = try AES.GCM.seal(plain, using: key).combined else { throw CocoaError(.fileWriteUnknown) }
        return header + salt + sealed
    }

    static func read(_ url: URL, password: String) throws -> VoiceArchive {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= limit else {
            throw CocoaError(.fileReadTooLarge)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let offset = header.count + 16
        guard data.starts(with: header), data.count > offset else { throw CocoaError(.fileReadCorruptFile) }
        let key = try derive(password, salt: data.subdata(in: header.count..<offset))
        let box = try AES.GCM.SealedBox(combined: data.dropFirst(offset))
        let plain = try AES.GCM.open(box, using: key)
        let archive = try PropertyListDecoder().decode(VoiceArchive.self, from: plain)
        guard archive.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return archive
    }
}

private struct EncryptedDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let value = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        data = value
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct DataSafetyView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var context
    @State private var password = ""
    @State private var includeAudio = false
    @State private var applySettings = false
    @State private var document: EncryptedDocument?
    @State private var exporting = false
    @State private var importing = false
    @State private var preview: VoiceArchive?
    @State private var busy = false
    @State private var message = ""
    @State private var files: [URL] = []
    @State private var bytes: Int64 = 0
    @State private var pendingDelete: URL?
    @State private var clearHistory = false
    @State private var days = 30
    @State private var checkpoint: URL?

    var body: some View {
        Form {
            if busy { ProgressView("Working…") }
            if !message.isEmpty { Text(message) }
            Section("Encrypted backup") {
                SecureField("Passphrase (12+ characters)", text: $password)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onChange(of: password) { _, _ in preview = nil }
                Toggle("Include meeting audio", isOn: $includeAudio)
                Text("Includes notes, meetings, history, vocabulary, snippets and preferences. API keys are excluded. Keep the passphrase safe. Maximum file size 96 MB.")
                    .font(.footnote)
                Button("Export to Files") { exportBackup() }
                    .disabled(password.count < 12)
                Button("Preview backup from Files") { importing = true }
                    .disabled(password.count < 12)
            }
            if let preview {
                Section("Restore preview") {
                    Text("\(preview.meetingRows.count) meetings, \(preview.quickNoteRows.count) notes, \(preview.dictationRecordRows.count) dictations, \(preview.dictionaryEntryRows.count) terms, \(preview.voiceSnippetRows.count) snippets, \(preview.recordings.count) recordings.")
                    Text("Existing records with matching IDs stay unchanged. A local safety copy of current text and settings uses this passphrase. Audio stays in place.")
                    Toggle("Apply preferences in Privacy Mode", isOn: $applySettings)
                    Button("Merge missing records") { merge(preview) }
                }
            }
            if let checkpoint {
                ShareLink("Save pre-restore backup", item: checkpoint)
            }
            Section("Recording storage") {
                Text(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
                Text("Meeting audio is retained. Successful temporary recordings are removed. Unlinked recordings below may contain interrupted notes or dictations.")
                    .font(.footnote)
                ForEach(files, id: \.self) { url in
                    VStack(alignment: .leading) {
                        Text(url.lastPathComponent).font(.caption)
                        HStack {
                            ShareLink("Save audio", item: url)
                            Spacer()
                            Button("Recover note") { recover(url) }
                            Spacer()
                            Button("Delete", role: .destructive) { pendingDelete = url }
                        }.buttonStyle(.borderless)
                    }
                }
            }
            Section("Dictation history") {
                Picker("Keep last", selection: $days) {
                    ForEach([7, 30, 90], id: \.self) { Text("\($0) days").tag($0) }
                }
                Button("Remove older entries", role: .destructive) { clearHistory = true }
            }
        }
        .navigationTitle("Backup & storage")
        .disabled(busy || model.recorder.isRecording || !model.processingIDs.isEmpty)
        .interactiveDismissDisabled(busy)
        .onAppear { refresh() }
        .fileExporter(isPresented: $exporting, document: document, contentType: .data,
                      defaultFilename: "FlowVoice-\(Int(Date().timeIntervalSince1970)).fvbackup") { result in
            document = nil
            do { _ = try result.get(); message = "Encrypted backup exported." }
            catch { message = error.localizedDescription }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
            preview = nil
            guard case let .success(url) = result else { return }
            run {
                let pass = password
                preview = try await Task.detached { try BackupCodec.read(url, password: pass) }.value
                message = "Verified backup. Review before merging."
            }
        }
        .confirmationDialog("Delete this recording permanently?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { url in
            Button("Delete recording", role: .destructive) {
                do { try FileManager.default.removeItem(at: url); refresh() }
                catch { message = error.localizedDescription }
            }
        }
        .confirmationDialog("Delete dictations older than \(days) days?", isPresented: $clearHistory) {
            Button("Delete older entries", role: .destructive) {
                run {
                    try context.save()
                    let cutoff = Date().addingTimeInterval(-Double(days) * 86400)
                    for row in try context.fetch(FetchDescriptor<DictationRecord>()) where row.createdAt < cutoff {
                        context.delete(row)
                    }
                    do { try context.save() } catch { context.rollback(); throw error }
                    message = "History cleaned."
                }
            }
        }
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do { try await action() }
            catch { message = "Operation failed. Check passphrase, file size and storage. " + error.localizedDescription }
        }
    }

    private func exportBackup() {
        run {
            let archive = try VoiceArchive(context: context, settings: model.settings, audio: includeAudio)
            let pass = password
            let data = try await Task.detached { try BackupCodec.encode(archive, password: pass) }.value
            document = EncryptedDocument(data: data)
            exporting = true
        }
    }

    private func merge(_ archive: VoiceArchive) {
        run {
            let current = try VoiceArchive(context: context, settings: model.settings, audio: false)
            let pass = password
            let data = try await Task.detached { try BackupCodec.encode(current, password: pass) }.value
            let url = URL.documentsDirectory.appendingPathComponent("Before-restore-\(UUID()).fvbackup")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            checkpoint = url
            let added = try archive.merge(into: context)
            if applySettings {
                var settings = archive.settings
                settings.privacyMode = true
                settings.openAI = model.settings.openAI
                settings.groq = model.settings.groq
                model.settings = settings
                model.saveSettings()
            }
            model.publishPersonalizationCache()
            preview = nil
            refresh()
            message = "Restored \(added) records. Skipped \(archive.count - added) existing records."
        }
    }

    private func recover(_ url: URL) {
        run {
            let result = try await model.transcribeAndClean(fileURL: url, duration: 1,
                language: model.settings.languageCode, tone: model.settings.defaultTone, context: .notes)
            context.insert(QuickNote(title: "Recovered note", rawText: result.raw, cleanedText: result.cleaned))
            try context.save()
            message = "Recovered in Scratchpad. The recording was kept."
        }
    }

    private func refresh() {
        do {
            let linked = Set(try context.fetch(FetchDescriptor<Meeting>()).compactMap(\.audioFileName))
            var candidates: [URL] = []
            var total: Int64 = 0
            let fm = FileManager.default
            for folder in [AudioFileRecorder.directory, AppGroupConstants.containerURL].compactMap({ $0 }) {
                guard fm.fileExists(atPath: folder.path) else { continue }
                for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey]) {
                    let valid = folder == AudioFileRecorder.directory ? file.pathExtension == "m4a" :
                        file.lastPathComponent.hasPrefix("keyboard-dictation") && file.pathExtension == "wav"
                    guard valid else { continue }
                    total += Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
                    if !linked.contains(file.lastPathComponent), file != model.recorder.fileURL || !model.recorder.isRecording {
                        candidates.append(file)
                    }
                }
            }
            files = candidates
            bytes = total
            checkpoint = try fm.contentsOfDirectory(at: URL.documentsDirectory, includingPropertiesForKeys: [.creationDateKey])
                .filter { $0.lastPathComponent.hasPrefix("Before-restore-") && $0.pathExtension == "fvbackup" }
                .max { lhs, rhs in
                    let left = (try? lhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                    let right = (try? rhs.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? Date.distantPast
                    return left < right
                }
        } catch { message = error.localizedDescription }
    }
}
