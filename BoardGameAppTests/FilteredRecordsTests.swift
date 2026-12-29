import Foundation
import Testing
@testable import BoardGameApp

/// Serialized because every test installs its own `FakeGameServer` behind the
/// one URLProtocol stub.
@Suite("Records filtered by game", .serialized)
@MainActor
struct FilteredRecordsTests {

    @Test("Filtering finds records older than the loaded ones, and pages through them")
    func findsOlderRecords() async {
        // Azul is far beyond the first unfiltered page.
        let server = FakeGameServer(games: count(60, "catan") + count(180, "azul"))
        let store = await makeStore(server)
        let unfiltered = store.records
        #expect(!unfiltered.contains { $0.game == "azul" })

        await store.filterRecords(byGame: "azul")?.value
        #expect(store.filteredRecords.records.count == 50)
        #expect(store.filteredRecords.hasMore)

        for _ in 0..<10 where store.filteredRecords.hasMore { await store.filteredRecords.loadMore() }
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "azul"))
        #expect(store.records == unfiltered)

        store.filterRecords(byGame: nil)
        #expect(store.filteredRecords.records.isEmpty)
        #expect(store.records == unfiltered)
    }

    @Test("Records already on the device show while the filter loads")
    func showsKnownRecordsWhileLoading() async throws {
        let server = FakeGameServer(games: count(3, "catan") + count(2, "azul"))
        let store = await makeStore(server)

        server.hold(game: "azul")
        let load = store.filterRecords(byGame: "azul")
        #expect(store.filteredRecords.isLoading)
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "azul"))
        try await server.waitUntilHeld(game: "azul")
        server.release(game: "azul")
        await load?.value
        #expect(!store.filteredRecords.isLoading)
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "azul"))
    }

    @Test("Loading, failed, and no records are told apart, and retry recovers")
    func states() async {
        let server = FakeGameServer(games: count(60, "catan") + count(1, "azul"))
        let store = await makeStore(server)
        let filtered = store.filteredRecords

        server.failNextRequests(1)
        let load = store.filterRecords(byGame: "azul")
        #expect(filtered.isLoading)
        #expect(filtered.errorMessage == nil)
        await load?.value
        #expect(!filtered.isLoading)
        #expect(filtered.errorMessage != nil)
        #expect(filtered.records.isEmpty)
        // The unfiltered list has its own error state.
        #expect(store.errorMessage == nil)

        await filtered.retry()
        #expect(filtered.errorMessage == nil)
        #expect(filtered.records.map(\.id) == server.recordIDs(of: "azul"))

        await store.filterRecords(byGame: "wingspan")?.value
        #expect(!filtered.isLoading)
        #expect(filtered.errorMessage == nil)
        #expect(filtered.records.isEmpty)
        #expect(!filtered.hasMore)
    }

    @Test("A failed filtered page keeps the list and retries the same page")
    func retryFilteredPage() async {
        let server = FakeGameServer(games: count(70, "azul"))
        let store = await makeStore(server)
        await store.filterRecords(byGame: "azul")?.value

        server.failNextRequests(1)
        await store.filteredRecords.loadMore()
        #expect(store.filteredRecords.errorMessage != nil)
        #expect(!store.filteredRecords.isLoadingMore)
        #expect(store.filteredRecords.records.count == 50)

        await store.filteredRecords.retry()
        #expect(store.filteredRecords.errorMessage == nil)
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "azul"))
    }

    @Test("A slow response for the previous game is dropped")
    func quickSwitching() async throws {
        let server = FakeGameServer(games: count(60, "catan") + count(2, "azul") + count(3, "wingspan"))
        let store = await makeStore(server)

        server.hold(game: "azul")
        let slow = store.filterRecords(byGame: "azul")
        try await server.waitUntilHeld(game: "azul")
        await store.filterRecords(byGame: "wingspan")?.value
        server.release(game: "azul")
        await slow?.value

        #expect(store.filteredRecords.game == "wingspan")
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "wingspan"))
        #expect(!store.filteredRecords.isLoading)
    }

    @Test("Sign-out clears the filter and drops its late response")
    func signOut() async throws {
        let server = FakeGameServer(games: count(60, "catan") + count(2, "azul"))
        let store = await makeStore(server)

        server.hold(game: "azul")
        let load = store.filterRecords(byGame: "azul")
        try await server.waitUntilHeld(game: "azul")
        store.clear()
        server.release(game: "azul")
        await load?.value

        #expect(store.filteredRecords.game == nil)
        #expect(store.filteredRecords.records.isEmpty)
        #expect(!store.filteredRecords.isLoading)
        #expect(store.filteredRecords.errorMessage == nil)
    }

    @Test("Creates and deletes reach both lists")
    func createAndDelete() async {
        let server = FakeGameServer(games: count(2, "azul") + count(2, "catan"))
        let store = await makeStore(server)
        await store.filterRecords(byGame: "azul")?.value

        let azul = server.addNewest(game: "azul")
        store.prependRecord(azul)
        let catan = server.addNewest(game: "catan")
        store.prependRecord(catan)
        #expect(store.records.prefix(2).map(\.id) == [catan.id, azul.id])
        #expect(store.filteredRecords.records.map(\.id) == server.recordIDs(of: "azul"))

        let failure = await store.deleteRecord(id: azul.id)
        #expect(failure == nil)
        #expect(!store.records.contains { $0.id == azul.id })
        #expect(!store.filteredRecords.records.contains { $0.id == azul.id })
    }

    @Test("A record only the filter has loaded can be edited without disturbing the unfiltered list")
    func editOlderRecord() async throws {
        let server = FakeGameServer(games: count(60, "catan") + count(2, "azul"))
        let store = await makeStore(server)
        let unfiltered = store.records
        await store.filterRecords(byGame: "azul")?.value

        let original = try #require(store.filteredRecords.records.last)
        #expect(store.latestVersion(of: original) == original)
        let edited = server.edit(original, notes: "edited")
        store.replaceRecord(edited)

        #expect(store.latestVersion(of: original) == edited)
        #expect(store.filteredRecords.records.last == edited)
        #expect(store.records == unfiltered)

        // It turns up in its own place once paging gets there.
        store.filterRecords(byGame: nil)
        await store.loadMoreRecords()
        #expect(store.records.last == edited)
        #expect(store.records.count == 62)
    }

    @Test("Local changes survive a filtered response that predates them")
    func changesWhileLoading() async throws {
        let server = FakeGameServer(games: count(3, "azul"))
        let store = await makeStore(server)
        await store.filterRecords(byGame: "azul")?.value
        let before = store.filteredRecords.records

        server.hold(game: "azul")
        let refresh = Task { await store.filteredRecords.refresh() }
        try await server.waitUntilHeld(game: "azul")
        let created = server.addNewest(game: "azul")
        store.prependRecord(created)
        let edited = server.edit(before[1], notes: "edited")
        store.replaceRecord(edited)
        store.remove(recordID: before[2].id)
        server.release(game: "azul")
        await refresh.value

        #expect(store.filteredRecords.records == [created, before[0], edited])
    }

    @Test("A failed unfiltered page asks for a retry, which continues where it stopped")
    func retryUnfilteredPage() async {
        let server = FakeGameServer(games: count(70, "catan"))
        let store = await makeStore(server)

        server.failNextRequests(1)
        await store.loadMoreRecords()
        #expect(store.loadMoreRecordsError != nil)
        #expect(!store.isLoadingMoreRecords)
        #expect(store.records.count == 50)

        await store.loadMoreRecords()
        #expect(store.loadMoreRecordsError == nil)
        #expect(store.records.map(\.id) == server.recordIDs(of: "catan"))
    }

    @Test("Loading more without a first page also stops at a failure")
    func retryWithoutCursor() async {
        let server = FakeGameServer(games: count(5, "catan"))
        server.failNextRequests(1)
        let store = await makeStore(server)
        #expect(store.loadMoreRecordsError != nil)

        server.failNextRequests(1)
        await store.loadMoreRecords()
        #expect(store.loadMoreRecordsError != nil)

        await store.loadMoreRecords()
        #expect(store.loadMoreRecordsError == nil)
        #expect(store.allRecordsLoaded)

        // Nothing older to load, so a failed refresh must not offer it.
        server.failNextRequests(1)
        await store.refreshRecords()
        #expect(store.loadMoreRecordsError == nil)
    }

    // MARK: - Helpers

    private func count(_ count: Int, _ game: String) -> [String] {
        Array(repeating: game, count: count)
    }

    /// A signed-in store that has finished its initial load.
    private func makeStore(_ server: FakeGameServer) async -> UserDataStore {
        FilteredRecordsURLProtocol.server = server
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FilteredRecordsURLProtocol.self]
        let store = UserDataStore(
            api: APIClient(session: URLSession(configuration: configuration), tokenProvider: { "test-token" }),
            snapshots: SnapshotCache(directory: FileManager.default.temporaryDirectory.appending(path: "filter-\(UUID().uuidString)")),
        )
        await store.attach(session: AuthSession(
            token: "test-token",
            expiresAt: Date().addingTimeInterval(3600),
            user: AppUser(id: UUID(), email: nil, displayName: nil),
        ))
        return store
    }
}

/// In-memory stand-in for GET /api/records with `game` and `cursor`. A reply is
/// computed when its request arrives, so holding one reproduces a stale reply.
private final class FakeGameServer: @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data("[]".utf8)
    }

    struct NeverHeld: Error {}

    private let lock = NSLock()
    // All below guarded by `lock`. Newest first, each a second older than the last.
    private var records: [GameRecord]
    private var failuresLeft = 0
    private var gamesToHold: Set<String> = []
    private var heldDeliveries: [String: @Sendable () -> Void] = [:]

    /// One record per entry, newest first.
    init(games: [String]) {
        records = games.enumerated().map { index, game in
            FakeGameServer.makeRecord(game: game, second: 1_776_000_000 - index)
        }
    }

    func recordIDs(of game: String) -> [UUID] {
        lock.withLock { records.filter { $0.game == game }.map(\.id) }
    }

    func addNewest(game: String) -> GameRecord {
        lock.withLock {
            let newest = records.first.map { Int($0.createdAt.timeIntervalSince1970) } ?? 0
            let record = Self.makeRecord(game: game, second: newest + 1)
            records.insert(record, at: 0)
            return record
        }
    }

    func edit(_ record: GameRecord, notes: String) -> GameRecord {
        let edited = Self.makeRecord(
            id: record.id, game: record.game,
            second: Int(record.createdAt.timeIntervalSince1970), notes: notes,
        )
        lock.withLock { records = records.map { $0.id == edited.id ? edited : $0 } }
        return edited
    }

    func failNextRequests(_ count: Int) {
        lock.withLock { failuresLeft = count }
    }

    /// Hold the next reply to a request filtered to `game`.
    func hold(game: String) {
        lock.withLock { _ = gamesToHold.insert(game) }
    }

    func waitUntilHeld(game: String) async throws {
        for _ in 0..<1000 {
            if lock.withLock({ heldDeliveries[game] != nil }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw NeverHeld()
    }

    func release(game: String) {
        let deliver = lock.withLock { heldDeliveries.removeValue(forKey: game) }
        deliver?()
    }

    func handle(_ request: URLRequest, deliver: @escaping @Sendable (Reply) -> Void) {
        guard let url = request.url else { return deliver(Reply(status: 400)) }
        if request.httpMethod == "DELETE" {
            lock.withLock { records.removeAll { $0.id.uuidString == url.lastPathComponent } }
            return deliver(Reply(status: 204, body: Data()))
        }
        guard url.path == "/api/records" else { return deliver(Reply()) }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        let reply: Reply? = lock.withLock {
            if failuresLeft > 0 {
                failuresLeft -= 1
                return Reply(status: 503, body: Data("unavailable".utf8))
            }
            let reply = page(game: query["game"], cursor: query["cursor"], limit: Int(query["limit"] ?? "") ?? 100)
            guard let game = query["game"], gamesToHold.remove(game) != nil else { return reply }
            heldDeliveries[game] = { deliver(reply) }
            return nil
        }
        if let reply { deliver(reply) }
    }

    /// Call with `lock` held. The cursor is the last record's timestamp.
    private func page(game: String?, cursor: String?, limit: Int) -> Reply {
        let before = cursor.flatMap { Int($0) } ?? Int.max
        let remaining = records.filter {
            (game == nil || $0.game == game) && Int($0.createdAt.timeIntervalSince1970) < before
        }
        let page = Array(remaining.prefix(limit))
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        guard let body = try? encoder.encode(page) else { return Reply(status: 500) }
        var headers = ["Content-Type": "application/json"]
        if remaining.count > page.count, let last = page.last {
            headers["X-Next-Cursor"] = String(Int(last.createdAt.timeIntervalSince1970))
        }
        return Reply(headers: headers, body: body)
    }

    private static func makeRecord(id: UUID = UUID(), game: String, second: Int, notes: String? = nil) -> GameRecord {
        GameRecord(
            id: id, game: game, yearPublished: nil, variants: [], date: "2026-04-19",
            playerCount: 0, winners: [], notes: notes, players: [],
            createdAt: Date(timeIntervalSince1970: TimeInterval(second)),
        )
    }
}

private final class FilteredRecordsURLProtocol: URLProtocol, @unchecked Sendable {
    /// Set by each test before it sends a request; the suite is serialized.
    nonisolated(unsafe) static var server: FakeGameServer?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let server = Self.server, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        server.handle(request) { reply in
            let response = HTTPURLResponse(
                url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: reply.headers,
            )!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: reply.body)
            self.client?.urlProtocolDidFinishLoading(self)
        }
    }
}
