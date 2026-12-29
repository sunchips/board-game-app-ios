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
            // Don't block on hydration — the Create tab is fully local (game
            // catalog is hardcoded) and the Records / Players tabs render
            // their own per-section spinners while their data arrives.
            SignedInTabs()
        } else {
            LoginView()
        }
    }
}

private struct SignedInTabs: View {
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
