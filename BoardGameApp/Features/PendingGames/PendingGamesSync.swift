import SwiftUI

extension View {
    /// Uploads waiting games when the app comes to the foreground and when the
    /// device gets a connection. Signing in and launching are `AuthStore`'s job.
    func syncsPendingGames(_ pendingGames: PendingGamesStore) -> some View {
        modifier(PendingGamesSync(pendingGames: pendingGames))
    }
}

private struct PendingGamesSync: ViewModifier {
    let pendingGames: PendingGamesStore
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                Task { await pendingGames.sync() }
            }
            .task {
                for await _ in Connectivity.whenOnline() {
                    await pendingGames.sync()
                }
            }
    }
}
