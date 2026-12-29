import Foundation
import Testing
@testable import BoardGameApp

@Suite("Session cleanup — sign-out and user switching", .serialized)
@MainActor
struct SessionCleanupTests {

    // MARK: - UserDataStore

    @Test("Sign-out clears memory and deletes the snapshot file")
    func signOutDeletesSnapshot() async throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let user = makeSession()

        let attach = Task { await env.store.attach(session: user) }
        try await HeldRequest.next("/api/players").finish(json: playersJSON("Ann"))
        try await HeldRequest.next("/api/records").finish(json: recordsJSON)
        await attach.value
        #expect(env.store.players.map(\.name) == ["Ann"])
        #expect(env.store.records.count == 1)
        try await env.waitForSnapshot(of: user)

        await env.store.attach(session: nil)
        #expect(env.store.players.isEmpty)
        #expect(env.store.records.isEmpty)
        #expect(!env.hasSnapshot(of: user))
    }

    @Test("Refreshes that finish after sign-out are dropped")
    func lateRefreshAfterSignOut() async throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let user = makeSession()

        let attach = Task { await env.store.attach(session: user) }
        let players = try await HeldRequest.next("/api/players")
        let records = try await HeldRequest.next("/api/records")
        env.store.clear()
        #expect(!env.store.isHydrating)

        players.finish(json: playersJSON("Ann"))
        records.finish(status: 500, json: "{}")
        await attach.value

        #expect(env.store.players.isEmpty)
        #expect(env.store.errorMessage == nil)
        #expect(env.store.playersLastLoadedAt == nil)
        // Drains the write queue, so a stray save would be visible here.
        _ = env.snapshots.load(for: user.user.id)
        #expect(!env.hasSnapshot(of: user))
    }

    @Test("Switching users drops the previous user's late responses")
    func switchUsers() async throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let first = makeSession()
        let second = makeSession()

        let firstAttach = Task { await env.store.attach(session: first) }
        let oldPlayers = try await HeldRequest.next("/api/players")
        let oldRecords = try await HeldRequest.next("/api/records")

        let secondAttach = Task { await env.store.attach(session: second) }
        let newPlayers = try await HeldRequest.next("/api/players")
        let newRecords = try await HeldRequest.next("/api/records")

        oldPlayers.finish(json: playersJSON("Ann"))
        oldRecords.finish(json: recordsJSON)
        await firstAttach.value
        #expect(env.store.players.isEmpty)
        #expect(env.store.records.isEmpty)
        // The new user's own fetches are still running.
        #expect(env.store.isHydratingPlayers)
        #expect(env.store.isHydratingRecords)

        newPlayers.finish(json: playersJSON("Bo"))
        newRecords.finish(json: "[]")
        await secondAttach.value
        #expect(env.store.players.map(\.name) == ["Bo"])
        #expect(env.store.records.isEmpty)
        #expect(!env.store.isHydrating)
        #expect(!env.hasSnapshot(of: first))
    }

    // MARK: - SnapshotCache

    @Test("A write still pending at removal does not re-create the file")
    func pendingWriteLosesToRemoval() throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let user = makeSession()

        env.snapshots.save(for: user.user.id) {
            Thread.sleep(forTimeInterval: 0.1)
            return Data("{}".utf8)
        }
        env.snapshots.removeAll()
        #expect(env.snapshots.load(for: user.user.id) == nil)
        #expect(!env.hasSnapshot(of: user))
    }

    @Test("Orphaned snapshots go; the kept user's and unrelated files stay")
    func removesOnlyOrphanedSnapshots() throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let current = makeSession()
        let orphan = makeSession()
        try env.seedSnapshot(of: current)
        try env.seedSnapshot(of: orphan)
        let unrelated = ["snapshot-notes.json", "other.json"].map { env.directory.appending(path: $0) }
        for url in unrelated { try Data("{}".utf8).write(to: url) }

        env.snapshots.removeAll(except: current.user.id)
        #expect(env.hasSnapshot(of: current))
        #expect(!env.hasSnapshot(of: orphan))
        for url in unrelated { #expect(FileManager.default.fileExists(atPath: url.path)) }
    }

    // MARK: - AuthStore

    @Test("Launching signed out removes snapshots left by earlier versions")
    func signedOutLaunchRemovesOrphans() throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let orphan = makeSession()
        try env.seedSnapshot(of: orphan)

        let auth = env.makeAuthStore()
        #expect(!auth.isSignedIn)
        #expect(!env.hasSnapshot(of: orphan))
    }

    @Test("signOut clears drafts and the snapshot before returning")
    func signOutClearsEverything() throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let user = makeSession()
        let auth = env.makeAuthStore()
        auth.begin(user)
        _ = auth.drafts.draft(for: GameCatalog.catan)
        try env.seedSnapshot(of: user)

        auth.signOut()
        #expect(!auth.isSignedIn)
        #expect(!auth.drafts.hasDraft(slug: "catan"))
        #expect(!env.hasSnapshot(of: user))
    }

    @Test("Drafts survive the same user signing in again, but not another user")
    func draftsFollowTheUser() throws {
        let env = try Fixture()
        defer { env.tearDown() }
        let userID = UUID()
        let auth = env.makeAuthStore()
        auth.begin(makeSession(userID: userID))
        _ = auth.drafts.draft(for: GameCatalog.catan)

        auth.begin(makeSession(userID: userID))
        #expect(auth.drafts.hasDraft(slug: "catan"))

        auth.begin(makeSession())
        #expect(!auth.drafts.hasDraft(slug: "catan"))
    }

    // MARK: - APIClient

    @Test("Only a 401 for the current token counts as an expired session")
    func staleTokenIsIgnored() {
        var request = URLRequest(url: URL(string: "http://localhost/api/players")!)
        #expect(!APIClient.usedCurrentSession(request, currentToken: "new"))
        request.setValue("Bearer old", forHTTPHeaderField: "Authorization")
        #expect(!APIClient.usedCurrentSession(request, currentToken: "new"))
        #expect(APIClient.usedCurrentSession(request, currentToken: "old"))
        #expect(APIClient.usedCurrentSession(request, currentToken: nil))
    }
}

// MARK: - Fixtures

/// A store wired to a temporary snapshot directory and held network requests.
@MainActor
private struct Fixture {
    let directory: URL
    let snapshots: SnapshotCache
    let store: UserDataStore

    init() throws {
        HeldRequest.reset()
        directory = FileManager.default.temporaryDirectory.appending(path: "session-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        snapshots = SnapshotCache(directory: directory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [HeldRequest.self]
        let api = APIClient(session: URLSession(configuration: configuration), tokenProvider: { "token" })
        store = UserDataStore(api: api, snapshots: snapshots)
    }

    func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Uses its own Keychain key so the host app's session is left alone.
    func makeAuthStore() -> AuthStore {
        AuthStore(userData: store, sessionKey: "test-\(UUID().uuidString)")
    }

    func snapshotURL(of session: AuthSession) -> URL {
        directory.appending(path: "snapshot-\(session.user.id.uuidString).json")
    }

    func seedSnapshot(of session: AuthSession) throws {
        try Data("{}".utf8).write(to: snapshotURL(of: session))
    }

    func hasSnapshot(of session: AuthSession) -> Bool {
        FileManager.default.fileExists(atPath: snapshotURL(of: session).path)
    }

    func waitForSnapshot(of session: AuthSession) async throws {
        for _ in 0..<500 {
            if hasSnapshot(of: session) { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw TimedOut()
    }
}

private struct TimedOut: Error {}

private func makeSession(userID: UUID = UUID()) -> AuthSession {
    AuthSession(
        token: "token",
        expiresAt: Date().addingTimeInterval(3600),
        user: AppUser(id: userID, email: nil, displayName: nil),
    )
}

private func playersJSON(_ name: String) -> String {
    """
    [{"id": "\(UUID().uuidString)", "name": "\(name)", "is_self": false,
      "created_at": "2026-01-01T00:00:00Z", "updated_at": "2026-01-01T00:00:00Z"}]
    """
}

private let recordsJSON = """
    [{"id": "5E0C8F5A-6E0B-4B43-9B36-0D6B7B0C1A11", "game": "catan", "variants": [],
      "date": "2026-01-01", "player_count": 0, "winners": [], "players": [],
      "created_at": "2026-01-01T00:00:00Z"}]
    """

/// Holds each request open until the test finishes it, so tests decide the
/// order in which responses arrive.
private final class HeldRequest: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var held: [HeldRequest] = []

    static func reset() {
        lock.withLock { held.removeAll() }
    }

    /// The oldest unclaimed request for `path`, waiting for it if necessary.
    static func next(_ path: String) async throws -> HeldRequest {
        for _ in 0..<500 {
            if let request = take(path) { return request }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw TimedOut()
    }

    private static func take(_ path: String) -> HeldRequest? {
        lock.withLock {
            guard let index = held.firstIndex(where: { $0.request.url?.path == path }) else { return nil }
            return held.remove(at: index)
        }
    }

    func finish(status: Int = 200, json: String) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"],
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.lock.withLock { Self.held.append(self) } }
    override func stopLoading() {}
}
