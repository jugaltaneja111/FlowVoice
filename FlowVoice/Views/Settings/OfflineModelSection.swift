import SwiftUI
import FlowVoiceCore

struct OfflineModelSection: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var store: OfflineModelStore
    @State private var confirmsRemoval = false

    init(_ store: OfflineModelStore) { self.store = store }

    private var name: String { store.model.name }
    private var size: String { ByteCountFormatter.string(fromByteCount: store.downloadBytes, countStyle: .file) }
    private var isOn: Binding<Bool> {
        Binding(get: { store.isOn(app.settings) }, set: { store.turn($0, &app.settings) })
    }

    var body: some View {
        Section {
            if !store.supported {
                Text("This iPhone doesn’t have enough memory for the model. It needs 6 GB.")
                    .foregroundStyle(FlowTheme.secondary)
            } else {
                content
            }
        } header: {
            Text(store.model.engine == .tiny ? "Offline: TinyASR" : "Offline: Nemotron")
        } footer: {
            switch store.model.engine {
            case .tiny: Text("Small and quick, without internet. Choose from \(TinyLanguages.all.count) languages, and it finds out which of yours you are speaking, also in a mix of Hindi and English. ElevenLabs falls back to it too. TinyASR and its models: Apache 2.0.")
            case .nemotron: Text("NVIDIA Nemotron 3.5 understands Hindi, English and a mix of both without internet, and finds the language itself. ElevenLabs falls back to it too. Model licence: OpenMDW 1.1. Runs with FluidAudio, Apache 2.0.")
            }
        }
        .confirmationDialog("Remove \(name)?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { store.remove() }
        } message: {
            Text("This deletes the downloaded model." + (isOn.wrappedValue ? " FlowVoice then uses Apple Speech on this iPhone." : ""))
        }
    }

    /// Only TinyASR has its languages apart.
    @ViewBuilder private var languages: some View {
        if store.model.engine == .tiny {
            NavigationLink { TinyLanguagesView(store) } label: {
                LabeledContent("Languages") { Text(store.chosen.compactMap { TinyLanguages.language($0)?.name }.joined(separator: ", ")) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .absent:
            languages
            Button("Download \(name) (\(size))") { store.install() }
            Text("Use Wi-Fi. You can leave FlowVoice while it downloads. It turns on when it is ready.")
                .font(.footnote).foregroundStyle(FlowTheme.secondary)
        case .downloading(let progress):
            ProgressView(value: progress) { Text("Downloading… \(Int(progress * 100))%").monospacedDigit() }
            Button("Cancel download", role: .destructive) { store.remove() }
        case .preparing:
            HStack(spacing: 12) {
                ProgressView()
                Text(store.model.engine == .tiny ? "Setting up…" : "Setting up for this iPhone. Keep FlowVoice open; this can take a few minutes.")
            }
        case .ready:
            Toggle("Use \(name)", isOn: isOn)
            languages
            if isOn.wrappedValue {
                if !app.settings.offlineEngineReads(app.settings.languageCode) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(LanguageCatalog.language(for: app.settings.languageCode).name) is set above, so Apple Speech is used.")
                            .font(.footnote).foregroundStyle(FlowTheme.secondary)
                        if let first = store.chosen.lazy.compactMap(TinyLanguages.language).first(where: { !$0.localeCode.isEmpty }) {
                            Button("Set \(first.name) instead") { app.settings.languageCode = first.localeCode }
                        }
                    }
                }
                Toggle(isOn: $app.settings.offlineModelInKeyboard) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Also for the keyboard")
                        Text("Needs an extra tap: iPhone keyboards can’t hold the model, so FlowVoice opens to transcribe. When this is off, the keyboard uses Apple Speech.")
                            .font(.footnote).foregroundStyle(FlowTheme.secondary)
                    }
                }
            }
            Button("Remove model", role: .destructive) { confirmsRemoval = true }
        case .failed(let message):
            Text(message).foregroundStyle(FlowTheme.secondary)
            Button("Try again") { store.install() }
            Button("Remove", role: .destructive) { store.remove() }
        }
    }
}
