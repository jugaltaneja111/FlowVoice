import SwiftUI
import SwiftData
import FlowVoiceCore

struct RootTabView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var modelContext

    var body: some View {
        ZStack(alignment: .bottom) {
            FlowScreenBackground()
            Group {
                switch model.selectedTab {
                case .notetaker:
                    NavigationStack { MeetingsView() }
                case .dictation:
                    HomeView()
                case .myVoice:
                    PersonalizeView()
                case .scratchpad:
                    NavigationStack { NotesView() }
                }
            }
            .padding(.bottom, 78)

            FlowTabBar(selection: $model.selectedTab)
        }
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
