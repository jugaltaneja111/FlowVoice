import SwiftUI
import SwiftData
import FlowVoiceCore

struct RootTabView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        TabView(selection: $model.selectedTab) {
            HomeView()
                .tabItem { Label("Dictate", systemImage: "waveform") }
                .tag(AppTab.home)
            MeetingsView()
                .tabItem { Label("Meetings", systemImage: "person.3") }
                .tag(AppTab.meetings)
            NotesView()
                .tabItem { Label("Notes", systemImage: "note.text") }
                .tag(AppTab.notes)
            PersonalizeView()
                .tabItem { Label("Personalize", systemImage: "text.book.closed") }
                .tag(AppTab.personalize)
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(AppTab.settings)
        }
        .tint(Color.accentColor)
        .onAppear {
            model.attach(context: modelContext)
            model.settings.languageCode = LanguageCatalog.sanitizedLanguageCode(model.settings.languageCode)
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
