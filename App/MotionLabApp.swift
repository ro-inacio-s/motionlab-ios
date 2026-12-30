import SwiftUI
import SwiftData

@main
struct MotionLabApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
        .modelContainer(for: [SessionRecord.self, SwingRecord.self, ReferenceRecord.self])
    }
}

struct RootView: View {
    @AppStorage("seenFilmingGuide") private var seenGuide = false
    @State private var showGuide = false

    var body: some View {
        TabView {
            SessionsView()
                .tabItem { Label("Sessões", systemImage: "list.bullet.rectangle") }
            NewSessionView()
                .tabItem { Label("Nova", systemImage: "plus.circle.fill") }
            ReferencesView()
                .tabItem { Label("Referências", systemImage: "star") }
            EvolutionView()
                .tabItem { Label("Evolução", systemImage: "chart.line.uptrend.xyaxis") }
            SettingsView()
                .tabItem { Label("Ajustes", systemImage: "gearshape") }
        }
        .onAppear { if !seenGuide { showGuide = true } }
        .sheet(isPresented: $showGuide, onDismiss: { seenGuide = true }) {
            NavigationStack {
                FilmingGuideView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Entendi") { showGuide = false }
                        }
                    }
            }
        }
    }
}
