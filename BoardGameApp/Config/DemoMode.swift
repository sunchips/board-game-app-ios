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

    static var session: AuthSession? {
        guard serverURL != nil else { return nil }
        return AuthSession(
            token: "demo",
            expiresAt: .distantFuture,
            user: AppUser(
                id: UUID(uuidString: "00000000-0000-4000-8000-0000000000AA")!,
                email: "alex@example.com",
                displayName: "Alex Example",
            ),
        )
    }
}
#endif
