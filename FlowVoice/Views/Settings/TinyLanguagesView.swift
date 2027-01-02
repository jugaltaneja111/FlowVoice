import SwiftUI
import FlowVoiceCore

/// Which languages TinyASR listens for. Each is downloaded when it is ticked.
struct TinyLanguagesView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var store: OfflineModelStore
    @State private var query = ""
    @State private var removing: TinyPack?

    init(_ store: OfflineModelStore) { self.store = store }

    private var chosen: [String] { store.chosen }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

    private func matches(_ language: TinyLanguage) -> Bool {
        let text = query.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || language.name.localizedCaseInsensitiveContains(text) || language.nativeName.localizedCaseInsensitiveContains(text)
    }

    var body: some View {
        List {
            if let problem = store.problem {
                Section { Text(problem).foregroundStyle(FlowTheme.secondary) }
            }
            let mine = chosen.compactMap(TinyLanguages.language).filter(matches)
            if !mine.isEmpty {
                Section {
                    ForEach(mine) { row($0) }
                } header: { Text("Your languages") } footer: {
                    Text("FlowVoice finds out which of these you are speaking. The fewer there are, the surer it is, so tick only what you speak.")
                }
            }
            if store.state != .ready, query.isEmpty { firstDownload }
            Section {
                ForEach(TinyLanguages.all.filter { !chosen.contains($0.code) && matches($0) }) { row($0) }
            } header: { Text("More languages") } footer: {
                Text("Some languages come together in one download. Once it is here, the others in it need no more.")
            }
            if store.state == .ready, query.isEmpty {
                Section("Downloaded") {
                    ForEach(TinyLanguages.packs.filter { store.present.contains($0.id) }) { pack in
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pack.names)
                                Text(size(pack.file.bytes)).font(.footnote).foregroundStyle(FlowTheme.secondary)
                            }
                            Spacer()
                            if store.canRemove(pack) {
                                Button("Remove", role: .destructive) { removing = pack }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel("Remove \(pack.names)")
                            }
                        }
                    }
                }
            }
        }
        .searchable(text: $query, prompt: "Search \(TinyLanguages.all.count) languages")
        .navigationTitle("Languages")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove this download?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { pack in
            Button("Remove", role: .destructive) { store.remove(pack) }
        } message: { pack in
            Text("\(pack.names) can be downloaded again at any time.")
        }
    }

    @ViewBuilder private var firstDownload: some View {
        Section {
            switch store.state {
            case .absent: Button("Download TinyASR (\(size(store.downloadBytes)))") { store.install() }
            case .downloading(let progress): ProgressView(value: progress) { Text("Downloading… \(Int(progress * 100))%").monospacedDigit() }
            case .preparing: HStack(spacing: 12) { ProgressView(); Text("Setting up…") }
            case .failed(let message):
                Text(message).foregroundStyle(FlowTheme.secondary)
                Button("Try again") { store.install() }
            case .ready: EmptyView()
            }
        }
    }

    private func row(_ language: TinyLanguage) -> some View {
        let on = chosen.contains(language.code), pack = TinyLanguages.pack(of: language.code)
        let progress = pack.flatMap { store.isWanted(language.code) ? store.adding[$0.id] : nil }
        return Button { withAnimation { store.toggle(language) } } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? FlowTheme.lavender : FlowTheme.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    Text(language.name).foregroundStyle(FlowTheme.ink)
                    Text(language.nativeName).font(.footnote).foregroundStyle(FlowTheme.secondary)
                }
                Spacer()
                if let progress {
                    ProgressView(value: progress).frame(width: 64)
                } else if !on, let pack {
                    Text(extra(pack)).font(.footnote).foregroundStyle(FlowTheme.secondary).monospacedDigit()
                    if store.state == .ready, !store.present.contains(pack.id) {
                        Image(systemName: "arrow.down.circle").foregroundStyle(FlowTheme.lavender)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The last one stays on.
        .disabled(on && chosen.count == 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(language.name)
        .accessibilityValue(progress.map { "Downloading, \(Int($0 * 100))%" } ?? (on ? "On" : pack.map(extra) ?? ""))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }

    /// What ticking a language costs.
    private func extra(_ pack: TinyPack) -> String {
        let free = store.state == .ready ? store.present.contains(pack.id) : TinyLanguages.packs(for: chosen).contains(pack)
        return free ? "No extra download" : size(pack.file.downloadBytes)
    }
}
