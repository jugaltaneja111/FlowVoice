import SwiftUI
import SwiftData
import FlowVoiceCore

struct PersonalizeView: View {
    @EnvironmentObject private var model: AppModel
    @Query(sort: \DictionaryEntry.term) private var dictionary: [DictionaryEntry]
    @Query(sort: \VoiceSnippet.triggerPhrase) private var snippets: [VoiceSnippet]
    @State private var path: [MyVoiceRoute] = []

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 12) {
                    voiceCard(
                        icon: "character.book.closed",
                        title: "Dictionary",
                        subtitle: "\(dictionary.count) words",
                        tagline: "Teach FlowVoice your words"
                    ) { path.append(.dictionary) }
                    voiceCard(
                        icon: "text.badge.plus",
                        title: "Snippets",
                        subtitle: "\(snippets.count) snippets",
                        tagline: "Say a little. Write a lot"
                    ) { path.append(.snippets) }
                    voiceCard(
                        icon: "waveform",
                        title: "Style",
                        subtitle: model.settings.defaultTone.displayName,
                        tagline: "Choose how you sound"
                    ) { path.append(.style) }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
            .background(FlowScreenBackground())
            .navigationTitle("My Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    FlowToolbarMenuButton { model.showSettings = true }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if model.settings.recordThroughApp {
                        MicrophoneSwitch(audio: model.audioSession, recorder: model.recorder)
                    }
                }
            }
            .navigationDestination(for: MyVoiceRoute.self) { route in
                switch route {
                case .dictionary:
                    DictionaryEditorView()
                case .snippets:
                    SnippetEditorView()
                case .style:
                    StyleSettingsView()
                }
            }
        }
    }

    private func voiceCard(icon: String, title: String, subtitle: String, tagline: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FlowCard {
                HStack(spacing: 14) {
                    Image(systemName: icon)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(FlowTheme.lavender)
                        .frame(width: 40, height: 40)
                        .background(FlowTheme.lavenderTint, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.headline).foregroundStyle(FlowTheme.ink)
                        Text(subtitle).font(.subheadline).foregroundStyle(FlowTheme.secondary)
                        Text(tagline).font(.caption).foregroundStyle(FlowTheme.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundStyle(FlowTheme.secondary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

enum MyVoiceRoute: Hashable {
    case dictionary
    case snippets
    case style
}

struct StyleSettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var showPicker = false

    var body: some View {
        VStack(spacing: 18) {
            Text("Your default sound")
                .font(.system(size: 32, weight: .regular, design: .serif))
            Text("Flow will use this sound for all your dictations. You can change it anytime from the keyboard.")
                .font(.subheadline)
                .foregroundStyle(FlowTheme.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)

            Button {
                showPicker = true
            } label: {
                FlowCard {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(model.settings.defaultTone.displayName).font(.title3.weight(.semibold))
                            Text(model.settings.defaultTone.subtitle).foregroundStyle(FlowTheme.secondary)
                            Text(model.settings.defaultTone.previewText)
                                .font(.subheadline)
                                .padding(10)
                                .background(FlowTheme.lavenderTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(FlowTheme.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            Spacer()
        }
        .padding(.top, 16)
        .padding(.horizontal, 0)
        .background(FlowScreenBackground())
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPicker) {
            DefaultSoundSheet()
                .environmentObject(model)
        }
    }
}

struct DefaultSoundSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: ToneStyle = .casual

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(ToneStyle.allCases) { tone in
                        Button {
                            draft = tone
                        } label: {
                            FlowCard {
                                HStack(alignment: .top) {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(tone.displayName).font(.title3.weight(.semibold)).foregroundStyle(FlowTheme.ink)
                                        Text(tone.subtitle).foregroundStyle(FlowTheme.secondary)
                                        HStack(alignment: .top, spacing: 8) {
                                            Text(String(tone.displayName.prefix(1)).uppercased())
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                                .frame(width: 28, height: 28)
                                                .background(Color.indigo, in: Circle())
                                            Text(tone.previewText)
                                                .font(.subheadline)
                                                .foregroundStyle(FlowTheme.ink)
                                                .padding(10)
                                                .background(FlowTheme.lavenderTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: draft == tone ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(draft == tone ? FlowTheme.lavender : FlowTheme.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .background(FlowScreenBackground())
            .navigationTitle("Default Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.settings.defaultTone = draft
                        model.saveSettings()
                        dismiss()
                    }
                }
            }
            .onAppear { draft = model.settings.defaultTone }
        }
    }
}

struct DictionaryEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \DictionaryEntry.term) private var dictionary: [DictionaryEntry]
    @State private var newTerm = ""
    @State private var newSpoken = ""

    var body: some View {
        List {
            Section("Add a word") {
                TextField("Canonical term", text: $newTerm)
                TextField("Spoken forms, comma separated", text: $newSpoken)
                Button("Add term") { addTerm() }
                    .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section("\(dictionary.count) words") {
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
                    model.saveChanges(modelContext)
                    model.publishPersonalizationCache()
                }
            }
        }
        .navigationTitle("Dictionary")
    }

    private func addTerm() {
        let forms = newSpoken.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        modelContext.insert(DictionaryEntry(term: newTerm.trimmingCharacters(in: .whitespacesAndNewlines), spokenForms: forms))
        model.saveChanges(modelContext)
        model.publishPersonalizationCache()
        newTerm = ""
        newSpoken = ""
    }
}

struct SnippetEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \VoiceSnippet.triggerPhrase) private var snippets: [VoiceSnippet]
    @State private var newTrigger = ""
    @State private var newTemplate = ""

    var body: some View {
        List {
            Section("Add a snippet") {
                TextField("Trigger phrase", text: $newTrigger)
                TextField("Template text", text: $newTemplate, axis: .vertical)
                Button("Add snippet") { addSnippet() }
                    .disabled(newTrigger.trimmingCharacters(in: .whitespaces).isEmpty || newTemplate.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Section("\(snippets.count) snippets") {
                ForEach(snippets) { snippet in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(snippet.triggerPhrase).font(.headline)
                        Text(snippet.templateText).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .onDelete { offsets in
                    offsets.map { snippets[$0] }.forEach(modelContext.delete)
                    model.saveChanges(modelContext)
                    model.publishPersonalizationCache()
                }
            }
        }
        .navigationTitle("Snippets")
    }

    private func addSnippet() {
        modelContext.insert(
            VoiceSnippet(
                triggerPhrase: newTrigger.trimmingCharacters(in: .whitespacesAndNewlines),
                templateText: newTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        )
        model.saveChanges(modelContext)
        model.publishPersonalizationCache()
        newTrigger = ""
        newTemplate = ""
    }
}
