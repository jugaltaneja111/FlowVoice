import SwiftUI
import FlowVoiceCore

@MainActor struct SettingsView: View {
    @StateObject private var pilot = DevicePilot.shared
    @ObservedObject private var sync = AccountSync.shared
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var openAIKey = ""
    @State private var groqKey = ""
    @State private var customKey = ""
    @State private var customModels: [String] = []
    @State private var customStatus = ""
    @State private var isFetchingCustom = false
    @State private var elevenLabsKey = ""
    @State private var showLanguagePicker = false
    @State private var keyStatus = ""
    @State private var confirmRemoval = false
    @State private var elevenLabsStatus = ""
    @State private var isTestingElevenLabs = false
    @State private var isRefreshingModels = false

    @AppStorage("flowvoice.appearance") private var appearance = "system"
    @AppStorage(KeyboardHistoryInbox.disabledKey, store: AppGroupConstants.sharedDefaults) private var historyDisabled = false
    @AppStorage("keyboard.suggestions", store: AppGroupConstants.sharedDefaults) private var suggestions = true
    @AppStorage("keyboard.autocorrect", store: AppGroupConstants.sharedDefaults) private var autocorrect = true
    @AppStorage("keyboard.swipe", store: AppGroupConstants.sharedDefaults) private var swipe = true
    @AppStorage("keyboard.haptics", store: AppGroupConstants.sharedDefaults) private var haptics = false
    @State private var loaded = false
    @State private var savedKeyPresent = false

    var body: some View {
        NavigationStack {
            List {
                AccountSyncPanel(pilot: pilot)
                Section {
                    NavigationLink { writing } label: {
                        LabeledContent { Text(model.settings.writingMode.rawValue) } label: {
                            Label("Writing", systemImage: "textformat")
                        }
                    }
                    NavigationLink { speech } label: {
                        LabeledContent {
                            Text(model.settings.speechEngine == .elevenLabs ? "ElevenLabs" : model.settings.activeOfflineModel(forKeyboard: false)?.name ?? "Apple")
                        } label: { Label("Transcription", systemImage: "waveform") }
                    }
                    NavigationLink { keyboard } label: { Label("Keyboard & history", systemImage: "keyboard") }
                    NavigationLink { cleanup } label: { Label("AI processing", systemImage: "wand.and.stars") }
                }
                Section("Services") {
                    NavigationLink { account } label: {
                        LabeledContent {
                            Text(savedKeyPresent ? "Key saved" : "Set up")
                        } label: { Label("ElevenLabs", systemImage: "waveform.circle") }
                    }
                    NavigationLink { services } label: { Label("Text services", systemImage: "key") }
                }
                Section {
                    Picker(selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    } label: { Label("Appearance", systemImage: "circle.lefthalf.filled") }
                    Toggle(isOn: $model.settings.privacyMode) {
                        settingsLabel("Privacy Mode", subtitle: "Keep transcription and cleanup on device")
                    }
                    NavigationLink { DataSafetyView() } label: {
                        Label("Backup, restore & storage", systemImage: "externaldrive")
                    }
                    LabeledContent("Version", value: "\(FlowVoiceCore.version) (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"))")
                    NavigationLink { diagnostics } label: { Label("Diagnostics", systemImage: "stethoscope") }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                SharedContainer.resetCache()
                loadKeys()
                model.keyboardSeen = model.ipcStore.keyboardHasBeenSeen()
            }
        }
        .onChange(of: model.settings) { _, _ in model.saveSettings() }
        .onChange(of: sync.arrivals) { _, _ in loadKeys() }
        .onChange(of: historyDisabled) { _, disabled in
            if disabled { model.ipcStore.saveLastInsertedText("") }
        }
    }

    private var writing: some View {
        Form {
            Section {
                Picker("Default mode", selection: $model.settings.writingMode) {
                    ForEach(WritingMode.allCases) { mode in Text(mode.rawValue).tag(mode) }
                }
                Text(model.settings.writingMode.instruction).font(.footnote).foregroundStyle(.secondary)
            } footer: {
                Text("Change modes in the keyboard menu or Dictation. Hinglish writes Hindi in English letters. Verbatim preserves the transcript as returned by the speech service.")
            }
            Section {
                Toggle("Write Hindi in English letters", isOn: $model.settings.englishLetters)
            } footer: {
                Text("कल आना becomes kal aana. Works on this iPhone in every mode except Verbatim, and in new meeting notes. History keeps the original.")
            }
            Section {
                Toggle("Paragraphs in long dictations", isOn: $model.settings.paragraphs)
            } footer: {
                Text("Adds paragraph breaks to text of more than about 300 characters, without internet. Not in Verbatim, and not when the keyboard records by itself.")
            }
            Section {
                Toggle("Voice commands", isOn: $model.settings.voiceCommands)
            } footer: {
                Text("Start with Flow, then a mode and your message. Try “Flow professional please send the report”. Say “Flow new line”, “Flow new paragraph” or “Flow bullet” alone to insert formatting. Verbatim ignores commands.\n\nWith or without this, say only “Scratch that” within a minute to take out the last dictation the keyboard typed.")
            }
            Section {
                ForEach(WritingMode.allCases) { mode in
                    Button {
                        if model.settings.favourites.contains(mode) {
                            model.settings.favourites.removeAll { $0 == mode }
                        } else { model.settings.favourites.append(mode) }
                    } label: {
                        Label(mode.rawValue, systemImage: model.settings.favourites.contains(mode) ? "star.fill" : "star")
                    }
                }
            } header: { Text("Favourite presets") } footer: {
                Text("Starred styles appear first in the Dictation menu.")
            }
            Section {
                TextField("Use British spelling and short sentences", text: $model.settings.writingInstructions, axis: .vertical)
                    .lineLimit(2...6)
                    .onChange(of: model.settings.writingInstructions) { _, value in
                        if value.count > 400 { model.settings.writingInstructions = String(value.prefix(400)) }
                    }
                Text(AppleFoundationCleanup.statusLabel).font(.caption)
            } header: { Text("Writing instructions") } footer: {
                Text("Up to 400 characters. Applied during Apple Intelligence cleanup on supported devices. Basic cleanup, Hinglish and Verbatim skip these instructions.")
            }
            Section("App automations") {
                Text("In Shortcuts, add an App automation for Is Opened and choose Set FlowVoice Keyboard Style. Add Is Closed with My default to reset. The override applies across the keyboard until reset or 30 minutes pass.")
            }
            Section("Personal dictionary") {
                Text("Open a dictation’s menu and choose Edit & rewrite. Correct a word or short phrase to review a dictionary suggestion before saving.")
            }
        }.navigationTitle("Writing")
    }

    private var speech: some View {
        Form {
            Section {
                Picker("Engine", selection: $model.settings.speechEngine) {
                    ForEach(SpeechEnginePreference.allCases) { engine in
                        Text(engine.displayName).tag(engine)
                    }
                }
                Button {
                    showLanguagePicker = true
                } label: {
                    settingsRow("Set language", subtitle: LanguageCatalog.language(for: model.settings.languageCode).name)
                }
                Toggle(isOn: $model.settings.quietModeDefault) {
                    settingsLabel("Quiet / whisper mode", subtitle: "Makes quiet speech louder before it is transcribed")
                }
            }
            OfflineModelSection(.tiny)
            OfflineModelSection(.nemotron)
            if model.settings.speechEngine == .elevenLabs {
                Section {
                    Picker("Keyboard mode", selection: $model.settings.elevenLabs.keyboardMode) {
                        ForEach(ElevenLabsKeyboardMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    NavigationLink("Models & advanced options") { advanced }
                    Toggle("Remove filler words", isOn: $model.settings.elevenLabs.removeFillerWords)
                    Toggle("Use dictionary hints", isOn: $model.settings.elevenLabs.usePersonalDictionaryAsKeyterms)
                    Text("Dictionary hints may incur an additional charge.")
                        .font(.footnote)
                        .foregroundStyle(FlowTheme.secondary)
                    Toggle("Identify meeting speakers", isOn: $model.settings.elevenLabs.speakerDiarizationInNotetaker)
                } header: { Text("ElevenLabs Scribe") } footer: {
                    Text("If Scribe is unavailable, FlowVoice tries on-device speech.")
                }
            }
            Section {
                LabeledContent("Last keyboard transcription",
                    value: AppGroupConstants.sharedDefaults.string(forKey: KeyboardSpeechOutcome.lastProviderKey) ?? "No result yet")
                    .font(.footnote)
            }
        }
        .navigationTitle("Transcription")
        .sheet(isPresented: $showLanguagePicker) { LanguagePickerView(selection: $model.settings.languageCode) }
    }

    private var advanced: some View {
        Form {
            Section("Keyboard") {
                Picker("Realtime model", selection: $model.settings.elevenLabs.realtimeModelID) {
                    ForEach(ElevenLabsModelCatalog.uniquePreservingOrder(model.settings.elevenLabs.realtimePickerChoices + [model.settings.elevenLabs.realtimeModelID]), id: \.self) { modelID in
                        Text(modelID).tag(modelID)
                    }
                }
                TextField("Custom realtime model ID", text: $model.settings.elevenLabs.customRealtimeModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section("Recorded audio") {
                Picker("Batch / Notetaker model", selection: $model.settings.elevenLabs.batchModelID) {
                    ForEach(ElevenLabsModelCatalog.uniquePreservingOrder(model.settings.elevenLabs.batchPickerChoices + [model.settings.elevenLabs.batchModelID]), id: \.self) { modelID in
                        Text(modelID).tag(modelID)
                    }
                }
                TextField("Custom batch model ID", text: $model.settings.elevenLabs.customBatchModelID)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
            }
            Section {
                Button(isRefreshingModels ? "Refreshing…" : "Refresh Models") {
                    Task { await refreshElevenLabsModels() }
                }
                .disabled(isRefreshingModels || model.settings.privacyMode)
                if !elevenLabsStatus.isEmpty { Text(elevenLabsStatus).font(.footnote) }
            } footer: { Text("Leave custom IDs blank to use the selected models.") }
        }.navigationTitle("Models")
    }

    private var keyboard: some View {
        Form {
            Section {
                Toggle("Save dictation history", isOn: Binding(
                    get: { !historyDisabled }, set: { historyDisabled = !$0 }))
            } footer: {
                Text("Includes dictations from the app and keyboard. Turning this off keeps earlier entries. Ordinary typing is excluded.")
            }
            Section {
                Toggle("Learn from my corrections", isOn: $model.settings.learnFromCorrections)
            } footer: {
                Text("When you fix a misheard word with the FlowVoice keyboard, it is added to your dictionary. For up to a minute after a dictation, the keyboard compares the text around the cursor on this iPhone. That text is not saved or sent.")
            }
            Section {
                Toggle("Keep recording when the screen turns off", isOn: $model.settings.recordThroughApp)
                if model.settings.recordThroughApp {
                    Picker("Keep the microphone ready for", selection: $model.settings.microphoneMinutes) {
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("1 hour").tag(60)
                        Text("Until I turn it off").tag(0)
                    }
                }
            } header: { Text("Recording") } footer: {
                Text(model.settings.recordThroughApp
                     ? "The first time, the keyboard’s microphone button opens FlowVoice for a moment to turn the microphone on, then returns to your app. If it does not return, go back yourself and keep talking. FlowVoice stays ready for the time above after each dictation, so the next ones start in the keyboard. You can also turn the microphone on or off with the switch at the top of FlowVoice. iOS shows an orange dot while the microphone is ready. Nothing is kept between dictations."
                     : "The keyboard records by itself. iOS pauses it when the screen turns off; what you said so far is kept.")
            }
            Section {
                Toggle("Word suggestions", isOn: $suggestions)
                Toggle("Auto-correction", isOn: $autocorrect)
                Toggle("Swipe typing", isOn: $swipe)
                Toggle("Vibrate on key press", isOn: $haptics)
            } header: { Text("Typing") } footer: {
                Text("Swipe typing: slide a finger over the letters of a word without lifting it. It knows English and Hindi in English letters. Delete removes the whole word if it is wrong. On an iPad, pull a letter down to type the small sign on it.")
            }
            Section("Keyboard setup") {
                Text("1. Settings → General → Keyboard → Keyboards → Add New Keyboard → FlowVoice.\n2. Enable Allow Full Access.\n3. Switch with the globe key and tap the microphone.")
                    .font(.footnote)
                    .foregroundStyle(FlowTheme.secondary)
            }
        }.navigationTitle("Keyboard & history")
    }

    private var account: some View {
        Form {
            Section {
                Picker("API region", selection: $model.settings.elevenLabs.region) {
                    ForEach(ElevenLabsRegion.allCases) { region in
                        Text(region.displayName).tag(region)
                    }
                }
                .onChange(of: model.settings.elevenLabs.region) { _, _ in
                    elevenLabsStatus = "Region changed. Test the connection again."
                }
            } footer: {
                Text("Use Global for a standard account. India is a separate Enterprise workspace with its own keys.")
                    .font(.footnote).foregroundStyle(FlowTheme.secondary)
            }
            Section("API key") {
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
                .buttonStyle(.borderless)
            }
            Section {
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
            }
        }.navigationTitle("ElevenLabs")
    }

    private var cleanup: some View {
        Form {
            Section {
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
            }
            Section {
                Text(model.router.routingDecision().reason)
            } footer: {
                Text("Dictation and the keyboard clean text on device. Cloud rewrites, summaries, Ask AI and editing, translating or proofreading selected text use a separate text provider key. These edits send the selected text, and your instruction if you speak one. On-Device Only also turns off cloud speech.")
            }
        }.navigationTitle("AI processing")
    }

    private var services: some View {
        Form {
            Section("OpenAI") {
                endpointFields(title: "OpenAI", config: $model.settings.openAI, key: $openAIKey, account: KeychainAccount.openAIAPIKey)
            }
            Section("Groq") {
                endpointFields(title: "Groq", config: $model.settings.groq, key: $groqKey, account: KeychainAccount.groqAPIKey)
            }
            Section {
                TextField("Address, such as https://openrouter.ai/api/v1", text: $model.settings.custom.baseURL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                SecureField("API key, if the service needs one", text: $customKey)
                TextField("Model", text: $model.settings.custom.chatModel)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button(isFetchingCustom ? "Fetching…" : "Fetch models") { Task { await fetchCustomModels() } }
                    .disabled(isFetchingCustom || model.settings.custom.baseURL.isEmpty)
                if !customModels.isEmpty {
                    Menu("Choose from \(customModels.count) models") {
                        ForEach(customModels, id: \.self) { name in
                            Button(name) { model.settings.custom.chatModel = name }
                        }
                    }
                }
                Button("Save custom key to Keychain") { saveKey(customKey, account: KeychainAccount.customAPIKey) }
                if !customStatus.isEmpty { Text(customStatus).font(.footnote).foregroundStyle(FlowTheme.secondary) }
            } header: {
                Text("Custom")
            } footer: {
                Text("Any service that works like OpenAI’s. To use it, choose Custom in AI processing. Your text goes to this address.")
            }
            if !keyStatus.isEmpty { Text(keyStatus) }
        }.navigationTitle("Text services")
    }

    private var diagnostics: some View {
        List {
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
            diagnostic("Keyboard memory", AppGroupConstants.sharedDefaults.string(forKey: "keyboard.memory") ?? "Open keyboard to check")
            diagnostic("Last dictation typed", AppGroupConstants.sharedDefaults.string(forKey: DeliveryReport.key) ?? "None yet")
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
        }.navigationTitle("Diagnostics")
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
        customKey = (try? model.secrets.get(account: KeychainAccount.customAPIKey)) ?? ""
        do {
            elevenLabsKey = try model.secrets.get(account: KeychainAccount.elevenLabsAPIKey) ?? ""
            savedKeyPresent = !elevenLabsKey.isEmpty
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
            savedKeyPresent = true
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

    private func fetchCustomModels() async {
        let typed = model.settings.custom.baseURL
        isFetchingCustom = true
        defer { isFetchingCustom = false }
        do {
            let found = try await OpenAICompatibleClient.models(at: typed, apiKey: customKey)
            guard typed == model.settings.custom.baseURL else { return }
            model.settings.custom.baseURL = found.address
            customModels = found.models
            customStatus = "\(found.models.count) model\(found.models.count == 1 ? "" : "s") found."
        } catch {
            customModels = []
            customStatus = error.localizedDescription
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
