import SwiftUI

@main
struct BoardGameAppApp: App {
    @State private var auth = AuthStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(auth)
                .environment(auth.userData)
                .environment(auth.drafts)
                .environment(auth.pendingGames)
                .syncsPendingGames(auth.pendingGames)
        }
    }
}

struct RootView: View {
    @Environment(AuthStore.self) private var auth

    var body: some View {
        if auth.isSignedIn {
            // Don't block on hydration — the Create tab works from the bundled or
            // cached game catalog and the Records / Players tabs render
            // their own per-section spinners while their data arrives.
            SignedInTabs()
        } else {
            LoginView()
        }
    }
}

private struct SignedInTabs: View {
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            Tab("Create", systemImage: "plus.circle.fill") {
                NavigationStack { GamePickerView() }
            }
            Tab("Records", systemImage: "list.bullet.rectangle") {
                NavigationStack { RecordsListView() }
            }
            Tab("Players", systemImage: "person.2.fill") {
                NavigationStack { PlayersView() }
            }
            Tab("Stats", systemImage: "chart.bar.fill") {
                NavigationStack { StatsView() }
            }
        }
        // At launch, after sign-in, and on returning to the app after a while.
        .task(id: scenePhase) {
            if scenePhase == .active { await CatalogStore.shared.refresh(ifOlderThan: 3600) }
        }
    }
}

#Preview {
    let auth = AuthStore()
    return RootView()
        .environment(auth)
        .environment(auth.userData)
        .environment(auth.drafts)
        .environment(auth.pendingGames)
}
