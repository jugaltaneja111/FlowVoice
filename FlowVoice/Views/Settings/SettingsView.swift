import SwiftUI
import FlowVoiceCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var openAIKey = ""
    @State private var groqKey = ""
    @State private var elevenLabsKey = ""
    @State private var showLanguagePicker = false
    @State private var keyStatus = ""
    @State private var confirmRemoval = false
    @State private var elevenLabsStatus = ""
    @State private var isTestingElevenLabs = false
    @State private var isRefreshingModels = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    NavigationLink {
                        DataSafetyView()
                    } label: {
                        Label("Backup, restore & storage", systemImage: "externaldrive")
                    }
                    settingsGroup("NOTETAKER") {
                        settingsRow("Calendar", subtitle: "Connect a calendar later")
                        settingsRow("Maximum recording length", subtitle: "2 hours")
                        settingsRow("Notetaker transcript retention", subtitle: "Forever")
                    }

                    settingsGroup("GENERAL") {
                        Button {
                            showLanguagePicker = true
                        } label: {
                            settingsRow("Set language", subtitle: LanguageCatalog.language(for: model.settings.languageCode).name)
                        }
                        Toggle(isOn: $model.settings.quietModeDefault) {
                            settingsLabel("Quiet / whisper mode", subtitle: "Use quieter capture by default")
                        }
                        Toggle(isOn: $model.settings.holdToDictate) {
                            settingsLabel("Hold to dictate", subtitle: "Keyboard records while the mic is held")
                        }
                        Toggle(isOn: $model.settings.privacyMode) {
                            settingsLabel("Privacy Mode", subtitle: "Keep transcription and cleanup on device")
                        }
                    }

                    settingsGroup("SPEECH ENGINE") {
                        Picker("Engine", selection: $model.settings.speechEngine) {
                            ForEach(SpeechEnginePreference.allCases) { engine in
                                Text(engine.displayName).tag(engine)
                            }
                        }
                        Text("ElevenLabs falls back to on-device Apple Speech if the device is offline, the API key is missing, or Scribe returns an error.")
                            .font(.footnote)
                            .foregroundStyle(FlowTheme.secondary)
                        SecureField("ElevenLabs API key", text: $elevenLabsKey)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        if !elevenLabsStatus.isEmpty {
                            Text(elevenLabsStatus).font(.footnote)
                        }
                        HStack {
                            Button(isTestingElevenLabs ? "Testing…" : "Test Connection") {
                                Task { await testElevenLabs() }
                            }
                            .disabled(isTestingElevenLabs || model.settings.privacyMode)
                            Spacer()
                            Button("Save key") {
                                saveElevenLabsKey()
                            }
                        }
                        Button("Remove saved key", role: .destructive) {
                            confirmRemoval = true
                        }
                        .confirmationDialog("Remove ElevenLabs key?", isPresented: $confirmRemoval) {
                            Button("Remove", role: .destructive) {
                                do {
                                    try model.secrets.delete(account: KeychainAccount.elevenLabsAPIKey)
                                    loadKeys()
                                } catch { elevenLabsStatus = error.localizedDescription }
                            }
                        }
                        Picker("API region", selection: $model.settings.elevenLabs.region) {
                            ForEach(ElevenLabsRegion.allCases) { region in
                                Text(region.displayName).tag(region)
                            }
                        }
                        .onChange(of: model.settings.elevenLabs.region) { _, _ in
                            elevenLabsStatus = "Region changed. Test the connection again."
                        }
                        Text("Use Global for a standard account. India is a separate Enterprise workspace with its own keys.")
                            .font(.footnote).foregroundStyle(FlowTheme.secondary)
                        LabeledContent("Last keyboard transcription",
                            value: AppGroupConstants.sharedDefaults.string(forKey: KeyboardSpeechOutcome.lastProviderKey) ?? "No result yet")
                            .font(.footnote)
                        Picker("Keyboard mode", selection: $model.settings.elevenLabs.keyboardMode) {
                            ForEach(ElevenLabsKeyboardMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        Picker("Realtime model", selection: $model.settings.elevenLabs.realtimeModelID) {
                            ForEach(ElevenLabsModelCatalog.uniquePreservingOrder(model.settings.elevenLabs.realtimePickerChoices + [model.settings.elevenLabs.realtimeModelID]), id: \.self) { modelID in
                                Text(modelID).tag(modelID)
                            }
                        }
                        TextField("Custom realtime model ID", text: $model.settings.elevenLabs.customRealtimeModelID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Picker("Batch / Notetaker model", selection: $model.settings.elevenLabs.batchModelID) {
                            ForEach(ElevenLabsModelCatalog.uniquePreservingOrder(model.settings.elevenLabs.batchPickerChoices + [model.settings.elevenLabs.batchModelID]), id: \.self) { modelID in
                                Text(modelID).tag(modelID)
                            }
                        }
                        TextField("Custom batch model ID", text: $model.settings.elevenLabs.customBatchModelID)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button(isRefreshingModels ? "Refreshing…" : "Refresh Models") {
                            Task { await refreshElevenLabsModels() }
                        }
                        .disabled(isRefreshingModels || model.settings.privacyMode)
                        Toggle("Remove filler words (no_verbatim)", isOn: $model.settings.elevenLabs.removeFillerWords)
                        Toggle("Use Personal Dictionary as Keyterms", isOn: $model.settings.elevenLabs.usePersonalDictionaryAsKeyterms)
                        Text("Keyterms add about $0.05/hr on top of Scribe transcription.")
                            .font(.footnote)
                            .foregroundStyle(FlowTheme.secondary)
                        Toggle("Speaker Diarization in Notetaker", isOn: $model.settings.elevenLabs.speakerDiarizationInNotetaker)
                        Text("Resolved speech engine: \(model.router.activeSpeechEngineLabel())")
                            .font(.footnote)
                            .foregroundStyle(FlowTheme.secondary)
                    }

                    settingsGroup("AI ENGINE & KEYS") {
                        Picker("Mode", selection: $model.settings.hybridMode) {
                            ForEach(HybridMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .disabled(model.settings.privacyMode)
                        Picker("Provider", selection: $model.settings.cloudProvider) {
                            ForEach(CloudProviderKind.allCases) { provider in
                                Text(provider.displayName).tag(provider)
                            }
                        }
                        if model.settings.cloudProvider == .openai {
                            endpointFields(title: "OpenAI", config: $model.settings.openAI, key: $openAIKey, account: KeychainAccount.openAIAPIKey)
                        } else {
                            endpointFields(title: "Groq", config: $model.settings.groq, key: $groqKey, account: KeychainAccount.groqAPIKey)
                        }
                        if !keyStatus.isEmpty {
                            Text(keyStatus).font(.footnote).foregroundStyle(FlowTheme.secondary)
                        }
                        Text(model.router.routingDecision().reason)
                            .font(.footnote)
                            .foregroundStyle(FlowTheme.secondary)
                    }

                    settingsGroup("DIAGNOSTICS") {
                        diagnostic("Full Access", model.ipcStore.keyboardHasFullAccess() ? "Enabled" : "Not reported yet")
                        diagnostic("Resolved App Group", AppGroupConstants.resolvedSuiteName)
                        diagnostic("App Group container", AppGroupConstants.isAppGroupAvailable ? "Available" : "Unavailable")
                        diagnostic(
                            "Profile App Groups",
                            AppGroupConstants.resolution.profileCandidates.isEmpty
                                ? "None found"
                                : AppGroupConstants.resolution.profileCandidates.joined(separator: ", ")
                        )
                        diagnostic(
                            "Candidate App Groups",
                            AppGroupConstants.resolution.allCandidates.joined(separator: ", ")
                        )
                        diagnostic("App Group probe", model.ipcStore.loadAppGroupProbe() == nil ? "Missing" : "Reachable")
                        diagnostic("Keyboard key at last check", AppGroupConstants.sharedDefaults.string(forKey: "keyboard.lastKeyCheck") ?? "Open keyboard to check")
                        diagnostic("Keychain group", AppGroupConstants.resolution.keychainAccessGroup ?? "Default")
                        diagnostic("Team ID", AppGroupConstants.resolution.teamIdentifier ?? "Unknown")
                        diagnostic("Microphone", PermissionService.microphoneStatusLabel)
                        diagnostic("Speech Recognition", PermissionService.speechStatusLabel)
                        diagnostic("Apple Intelligence", AppleFoundationCleanup.statusLabel)
                        diagnostic("Active engine", model.router.activeCleanupEngineLabel())
                        diagnostic("Speech engine", model.router.activeSpeechEngineLabel())
                        diagnostic("Realtime model", model.settings.elevenLabs.resolvedRealtimeModelID)
                        diagnostic("Batch model", model.settings.elevenLabs.resolvedBatchModelID)
                        diagnostic("Keyboard seen", model.keyboardSeen ? "Yes" : "Not yet")
                    }

                    settingsGroup("KEYBOARD") {
                        Text("1. Settings → General → Keyboard → Keyboards → Add New Keyboard → FlowVoice.\n2. Enable Allow Full Access.\n3. Switch with the globe key and tap the microphone. FlowVoice records in the keyboard when it can, and only opens the app if that path is unavailable.")
                            .font(.footnote)
                            .foregroundStyle(FlowTheme.secondary)
                    }
                }
                .padding(16)
            }
            .background(FlowScreenBackground())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .onAppear {
                SharedContainer.resetCache()
                loadKeys()
                model.keyboardSeen = model.ipcStore.keyboardHasBeenSeen()
            }
            .onChange(of: model.settings) { _, _ in
                model.saveSettings()
            }
            .sheet(isPresented: $showLanguagePicker) {
                LanguagePickerView(selection: $model.settings.languageCode)
            }
        }
    }

    private func settingsGroup(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(FlowTheme.secondary)
                .padding(.horizontal, 4)
            FlowCard {
                VStack(alignment: .leading, spacing: 14) {
                    content()
                }
            }
        }
    }

    private func settingsRow(_ title: String, subtitle: String) -> some View {
        HStack {
            settingsLabel(title, subtitle: subtitle)
            Spacer()
            Image(systemName: "chevron.right")
                .foregroundStyle(FlowTheme.secondary)
        }
    }

    private func settingsLabel(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).foregroundStyle(FlowTheme.ink)
            Text(subtitle).font(.caption).foregroundStyle(FlowTheme.secondary)
        }
    }

    private func diagnostic(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value)
                .foregroundStyle(FlowTheme.secondary)
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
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

    private func loadKeys() {
        openAIKey = (try? model.secrets.get(account: KeychainAccount.openAIAPIKey)) ?? ""
        groqKey = (try? model.secrets.get(account: KeychainAccount.groqAPIKey)) ?? ""
        do {
            elevenLabsKey = try model.secrets.get(account: KeychainAccount.elevenLabsAPIKey) ?? ""
            elevenLabsStatus = elevenLabsKey.isEmpty ? "No saved key in this app." : "Key loaded from Keychain."
            AppGroupConstants.sharedDefaults.set(!elevenLabsKey.isEmpty, forKey: "scribe.appHasKey")
        } catch { elevenLabsStatus = "Cannot read Keychain. " + error.localizedDescription }
    }

    @discardableResult
    private func saveElevenLabsKey() -> Bool {
        let value = elevenLabsKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else {
            elevenLabsStatus = "Enter a key first. Your saved key is unchanged."
            return false
        }
        do {
            let account = KeychainAccount.elevenLabsAPIKey
            try model.secrets.set(value, account: account)
            guard try model.secrets.get(account: account) == value else { throw SecretStoreError.invalidData }
            elevenLabsKey = value
            AppGroupConstants.sharedDefaults.set(true, forKey: "scribe.appHasKey")
            AppGroupConstants.sharedDefaults.removeObject(forKey: "keyboard.lastKeyCheck")
            elevenLabsStatus = "Saved and verified in the app’s Keychain."
            model.saveSettings()
            return true
        } catch {
            elevenLabsStatus = "Key could not be saved. " + error.localizedDescription
            return false
        }
    }

    private func testElevenLabs() async {
        let key = elevenLabsKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { elevenLabsStatus = "Enter a key first."; return }
        let region = model.settings.elevenLabs.region
        isTestingElevenLabs = true
        defer { isTestingElevenLabs = false }
        do {
            let result = try await ElevenLabsClient().testConnection(apiKey: key, region: region)
            guard region == model.settings.elevenLabs.region, key == elevenLabsKey.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            if saveElevenLabsKey() { elevenLabsStatus = result }
        } catch {
            guard region == model.settings.elevenLabs.region else { return }
            if case ScribeAccountError.rejected = error, region != .global {
                elevenLabsStatus = "Key rejected in " + region.displayName + ". For a standard account, select Global and test again."
            } else { elevenLabsStatus = error.localizedDescription }
        }
    }

    private func refreshElevenLabsModels() async {
        guard saveElevenLabsKey() else { return }
        isRefreshingModels = true
        defer { isRefreshingModels = false }
        do {
            let models = try await ElevenLabsClient().listModels(
                apiKey: elevenLabsKey,
                region: model.settings.elevenLabs.region
            )
            let ids = ElevenLabsModelCatalog.discoveredSpeechToTextIDs(from: models)
            model.settings.elevenLabs.discoveredModelIDs = ids
            model.saveSettings()
            elevenLabsStatus = ids.isEmpty
                ? "No Scribe models were listed. Presets and custom IDs still work."
                : "Found \(ids.count) speech-to-text model\(ids.count == 1 ? "" : "s")."
        } catch {
            elevenLabsStatus = error.localizedDescription
        }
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
