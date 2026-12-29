#if DEBUG
import Foundation

/// Lets the screenshot tests open the app signed in, against a local server
/// with sample data (`scripts/ci/demo_server.py`). Debug builds only, and only
/// when the launch environment names that server.
enum DemoMode {
    static let serverKey = "BOARD_GAME_DEMO_SERVER"

    static let serverURL: URL? = {
        guard let raw = ProcessInfo.processInfo.environment[serverKey],
              let url = URL(string: raw), let host = url.host(),
              // The made-up session must never reach a real server.
              ["localhost", "127.0.0.1"].contains(host)
        else { return nil }
        return url
    }()

    /// A new user on every launch, so nothing saved by an earlier one, such as an
    /// unfinished game, shows up.
    static let session: AuthSession? = {
        guard serverURL != nil else { return nil }
        return AuthSession(
            token: "demo",
            expiresAt: .distantFuture,
            user: AppUser(
                id: UUID(),
                email: "alex@example.com",
                displayName: "Alex Example",
            ),
        )
    }()
}
#endif
