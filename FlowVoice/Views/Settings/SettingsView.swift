import SwiftUI
import FlowVoiceCore

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var openAIKey = ""
    @State private var groqKey = ""
    @State private var showLanguagePicker = false
    @State private var keyStatus = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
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

                    settingsGroup("AI ENGINE & KEYS") {
                        Picker("Mode", selection: $model.settings.hybridMode) {
                            ForEach(HybridMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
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
                        diagnostic("Keychain group", AppGroupConstants.resolution.keychainAccessGroup ?? "Default")
                        diagnostic("Team ID", AppGroupConstants.resolution.teamIdentifier ?? "Unknown")
                        diagnostic("Microphone", PermissionService.microphoneStatusLabel)
                        diagnostic("Speech Recognition", PermissionService.speechStatusLabel)
                        diagnostic("Apple Intelligence", AppleFoundationCleanup.statusLabel)
                        diagnostic("Active engine", model.router.activeCleanupEngineLabel())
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
