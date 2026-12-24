import SwiftUI
import SwiftData
import FlowVoiceCore

struct RootTabView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        TabView(selection: $model.selectedTab) {
            MeetingsView()
                .tabItem { Label("Notetaker", systemImage: "pencil") }
                .tag(AppTab.notetaker)
            HomeView()
                .tabItem { Label("Dictation", systemImage: "mic") }
                .tag(AppTab.dictation)
            PersonalizeView()
                .tabItem { Label("My Voice", systemImage: "person.text.rectangle") }
                .tag(AppTab.myVoice)
            NotesView()
                .tabItem { Label("Scratchpad", systemImage: "doc.plaintext") }
                .tag(AppTab.scratchpad)
        }
        .safeAreaInset(edge: .top) {
            if model.saveFailed {
                Button("Unsaved changes · Retry save") { model.saveChanges(modelContext) }
                    .foregroundStyle(.red).padding(8)
            }
        }
        .overlay(alignment: .top) {
            if let on = model.microphoneNotice {
                MicrophoneNotice(on: on).padding(.top, 64)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: model.microphoneNotice)
        // Without this setting the keyboard records by itself, and the switch is not shown.
        .onChange(of: model.settings.recordThroughApp) { _, on in
            if !on { model.audioSession.deactivate() }
        }
        .tint(Color.indigo)
        .toolbarBackground(.visible, for: .tabBar)
        .sheet(isPresented: $model.showSettings) {
            SettingsView()
                .environmentObject(model)
        }
        .onAppear {
            model.attach(context: modelContext)
            model.settings.languageCode = LanguageCatalog.sanitizedLanguageCode(model.settings.languageCode)
            model.publishPersonalizationCache()
        }
        .alert("Something went wrong", isPresented: Binding(
            get: { model.lastError != nil },
            set: { if !$0 { model.lastError = nil } }
        )) {
            Button("OK", role: .cancel) { model.lastError = nil }
        } message: {
            Text(model.lastError ?? "")
        }
    }
}
