import SwiftUI
import FlowVoiceCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var openAIKey = ""
    @State private var groqKey = ""
    @State private var languageQuery = ""
    @State private var showLanguagePicker = false
    @State private var keyStatus = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Hybrid AI") {
                    Picker("Mode", selection: $model.settings.hybridMode) {
                        ForEach(HybridMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    Toggle("Offline / Privacy Mode", isOn: $model.settings.privacyMode)
                    Text(model.router.routingDecision().reason)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Auto uses the selected cloud provider when the device is online and a key is stored. Otherwise FlowVoice stays fully on-device.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Cloud provider") {
                    Picker("Provider", selection: $model.settings.cloudProvider) {
                        ForEach(CloudProviderKind.allCases) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                    if model.settings.cloudProvider == .openai {
                        endpointFields(
                            title: "OpenAI",
                            config: $model.settings.openAI,
                            key: $openAIKey,
                            account: KeychainAccount.openAIAPIKey
                        )
                    } else {
                        endpointFields(
                            title: "Groq",
                            config: $model.settings.groq,
                            key: $groqKey,
                            account: KeychainAccount.groqAPIKey
                        )
                    }
                    if !keyStatus.isEmpty {
                        Text(keyStatus).font(.footnote).foregroundStyle(.secondary)
                    }
                }

                Section("Dictation") {
                    Button {
                        showLanguagePicker = true
                    } label: {
                        HStack {
                            Text("Language")
                            Spacer()
                            Text(LanguageCatalog.language(for: model.settings.languageCode).name)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Toggle("Quiet / Whisper mode by default", isOn: $model.settings.quietModeDefault)
                    Toggle("Hold to dictate on keyboard", isOn: $model.settings.holdToDictate)
                    Toggle("Keep background audio session warm", isOn: Binding(
                        get: { model.audioSession.isActive },
                        set: { enabled in
                            Task {
                                if enabled {
                                    try? model.audioSession.activate(quietMode: model.settings.quietModeDefault)
                                } else {
                                    model.audioSession.deactivate()
                                }
                            }
                        }
                    ))
                }

                Section("Keyboard installation") {
                    walkthroughStep(1, "Open the iOS Settings app.")
                    walkthroughStep(2, "Go to General → Keyboard → Keyboards → Add New Keyboard.")
                    walkthroughStep(3, "Choose FlowVoice and allow Full Access so the keyboard can read the shared App Group.")
                    walkthroughStep(4, "In any text field, tap the globe key and switch to FlowVoice.")
                    walkthroughStep(5, "Tap Dictate. If the container session is idle, iOS opens FlowVoice once to start background audio, then you can return to the previous app.")
                    Text("Keyboard extensions cannot use the microphone directly. FlowVoice records in the container app and returns polished text through the App Group.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Shortcuts") {
                    Text("Use the Record Quick Note and Start Dictation Session shortcuts from the Shortcuts app, Lock Screen, or Action Button.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Settings")
            .onAppear {
                loadKeys()
                model.settings.languageCode = LanguageCatalog.sanitizedLanguageCode(model.settings.languageCode)
            }
            .onChange(of: model.settings) { _, _ in
                model.saveSettings()
            }
            .sheet(isPresented: $showLanguagePicker) {
                LanguagePickerView(selection: $model.settings.languageCode)
            }
        }
    }

    @ViewBuilder
    private func endpointFields(
        title: String,
        config: Binding<CloudEndpointConfig>,
        key: Binding<String>,
        account: String
    ) -> some View {
        SecureField("\(title) API key", text: key)
        TextField("Base URL", text: config.baseURL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        TextField("Transcription model", text: config.transcriptionModel)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        TextField("Chat model", text: config.chatModel)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        Button("Save \(title) key to Keychain") {
            saveKey(key.wrappedValue, account: account)
        }
        Button("Remove \(title) key", role: .destructive) {
            try? model.secrets.delete(account: account)
            key.wrappedValue = ""
            keyStatus = "\(title) key removed."
        }
    }

    private func walkthroughStep(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Color.accentColor.opacity(0.15), in: Circle())
            Text(text)
        }
    }

    private func loadKeys() {
        openAIKey = (try? model.secrets.get(account: KeychainAccount.openAIAPIKey)) ?? ""
        groqKey = (try? model.secrets.get(account: KeychainAccount.groqAPIKey)) ?? ""
    }

    private func saveKey(_ value: String, account: String) {
        do {
            if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try model.secrets.delete(account: account)
                keyStatus = "Key cleared."
            } else {
                try model.secrets.set(value.trimmingCharacters(in: .whitespacesAndNewlines), account: account)
                keyStatus = "Key stored in Keychain."
            }
        } catch {
            keyStatus = error.localizedDescription
        }
    }
}

struct LanguagePickerView: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List(LanguageCatalog.search(query)) { language in
                Button {
                    selection = language.code
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(language.name)
                            Text(language.nativeName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if language.code == selection {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .searchable(text: $query, prompt: "Search 100+ languages")
            .navigationTitle("Language")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}
