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
            MicrophoneReadyBar(audio: model.audioSession)
            if model.saveFailed {
                Button("Unsaved changes · Retry save") { model.saveChanges(modelContext) }
                    .foregroundStyle(.red).padding(8)
            }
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
