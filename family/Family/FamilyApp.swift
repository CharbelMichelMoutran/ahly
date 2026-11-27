import SwiftUI

@main
struct FamilyApp: App {
    @State private var store = Store()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .onOpenURL { store.open($0) }
                .task { await store.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await store.refresh() } }
            if phase == .background { Refresh.schedule() }
        }
        .backgroundTask(.appRefresh(Config.refreshTaskID)) {
            await Refresh.run()
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store

    var body: some View {
        switch store.phase {
        case .loading:
            ProgressView()
        case .unlinked:
            PairingView()
        case .linked:
            TabView {
                Tab("Today", systemImage: "sun.max") { TodayView() }
                Tab("Notes", systemImage: "note.text") { NotesView() }
                Tab("Settings", systemImage: "gearshape") { SettingsView() }
            }
        }
    }
}
