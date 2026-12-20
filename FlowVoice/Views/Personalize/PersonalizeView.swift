import SwiftUI
import SwiftData
import FlowVoiceCore

struct PersonalizeView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictionaryEntry.term) private var dictionary: [DictionaryEntry]
    @Query(sort: \VoiceSnippet.triggerPhrase) private var snippets: [VoiceSnippet]

    @State private var newTerm = ""
    @State private var newSpoken = ""
    @State private var newTrigger = ""
    @State private var newTemplate = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Tone & style") {
                    Picker("Default tone", selection: $model.settings.defaultTone) {
                        ForEach(ToneStyle.allCases) { tone in
                            Text(tone.displayName).tag(tone)
                        }
                    }
                    Picker("Context preset", selection: $model.settings.defaultContext) {
                        ForEach(ContextPreset.allCases) { preset in
                            Text(preset.displayName).tag(preset)
                        }
                    }
                    Text("Email leans formal, Chat leans very casual, and Notes stay conversational. The keyboard can override tone per dictation.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Personal dictionary") {
                    TextField("Canonical term", text: $newTerm)
                    TextField("Spoken forms, comma separated", text: $newSpoken)
                    Button("Add term") { addTerm() }
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                    ForEach(dictionary) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.term).font(.headline)
                            if !entry.spokenForms.isEmpty {
                                Text(entry.spokenForms.joined(separator: ", "))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { dictionary[$0] }.forEach(modelContext.delete)
                        try? modelContext.save()
                    }
                }

                Section("Voice snippets") {
                    TextField("Trigger phrase", text: $newTrigger)
                    TextField("Template text", text: $newTemplate, axis: .vertical)
                    Button("Add snippet") { addSnippet() }
                        .disabled(newTrigger.trimmingCharacters(in: .whitespaces).isEmpty || newTemplate.trimmingCharacters(in: .whitespaces).isEmpty)
                    ForEach(snippets) { snippet in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(snippet.triggerPhrase).font(.headline)
                            Text(snippet.templateText)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { snippets[$0] }.forEach(modelContext.delete)
                        try? modelContext.save()
                    }
                }
            }
            .navigationTitle("Personalize")
            .onChange(of: model.settings) { _, _ in
                model.saveSettings()
            }
        }
    }

    private func addTerm() {
        let forms = newSpoken
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        modelContext.insert(DictionaryEntry(term: newTerm.trimmingCharacters(in: .whitespacesAndNewlines), spokenForms: forms))
        try? modelContext.save()
        newTerm = ""
        newSpoken = ""
    }

    private func addSnippet() {
        modelContext.insert(
            VoiceSnippet(
                triggerPhrase: newTrigger.trimmingCharacters(in: .whitespacesAndNewlines),
                templateText: newTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
        try? modelContext.save()
        newTrigger = ""
        newTemplate = ""
    }
}
