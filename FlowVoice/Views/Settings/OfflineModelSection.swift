import SwiftUI
import FlowVoiceCore

struct OfflineModelSection: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var store = OfflineModelStore.shared
    @State private var confirmsRemoval = false

    private static let size = ByteCountFormatter.string(fromByteCount: OfflineModel.totalBytes, countStyle: .file)

    var body: some View {
        Section {
            if !OfflineModelStore.supported {
                Text("This iPhone doesn’t have enough memory for the model. It needs 6 GB.")
                    .foregroundStyle(FlowTheme.secondary)
            } else {
                content
            }
        } header: { Text("Offline Hindi & English") } footer: {
            Text("NVIDIA Nemotron 3.5 understands Hindi, English and a mix of both without internet, and finds the language itself. ElevenLabs falls back to it too. Model licence: OpenMDW 1.1. Runs with FluidAudio, Apache 2.0.")
        }
        .confirmationDialog("Remove the offline model?", isPresented: $confirmsRemoval, titleVisibility: .visible) {
            Button("Remove", role: .destructive) { store.remove() }
        } message: { Text("This frees about \(Self.size). FlowVoice then uses Apple Speech on this iPhone.") }
    }

    @ViewBuilder private var content: some View {
        switch store.state {
        case .absent:
            Button("Download Nemotron (\(Self.size))") { store.install() }
            Text("Use Wi-Fi. You can leave FlowVoice while it downloads.")
                .font(.footnote).foregroundStyle(FlowTheme.secondary)
        case .downloading(let progress):
            ProgressView(value: progress) { Text("Downloading… \(Int(progress * 100))%").monospacedDigit() }
            Button("Cancel download", role: .destructive) { store.remove() }
        case .preparing:
            HStack(spacing: 12) {
                ProgressView()
                Text("Setting up for this iPhone. Keep FlowVoice open; this can take a few minutes.")
            }
        case .ready:
            Toggle("Use Nemotron", isOn: $model.settings.offlineModel)
            if model.settings.offlineModel {
                if model.settings.speechEngine == .elevenLabs {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ElevenLabs is still your engine, so Nemotron only steps in when ElevenLabs is unavailable.")
                            .font(.footnote).foregroundStyle(FlowTheme.secondary)
                        Button("Switch to Nemotron") { model.settings.speechEngine = .onDevice }
                    }
                }
                Toggle("Write Hindi in English letters", isOn: $model.settings.englishLetters)
                Toggle(isOn: $model.settings.offlineModelInKeyboard) {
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
