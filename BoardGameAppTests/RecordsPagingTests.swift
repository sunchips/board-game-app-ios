import Foundation
import Testing
@testable import BoardGameApp

/// Serialized because every test installs its own `FakeRecordsServer` behind the
/// one URLProtocol stub.
@Suite("Records paging", .serialized)
@MainActor
struct RecordsPagingTests {

    @Test("A page request carries game, cursor and limit, and reads the next cursor header")
    func pageRequestAndHeader() async throws {
        let server = FakeRecordsServer(recordCount: 5)
        let api = makeAPI(server)

        let first = try await api.listRecordsPage(game: "catan", limit: 2)
        #expect(first.records.map(\.id) == Array(server.recordIDs.prefix(2)))
        let cursor = try #require(first.nextCursor)

        let second = try await api.listRecordsPage(game: "catan", cursor: cursor, limit: 3)
        #expect(second.records.map(\.id) == Array(server.recordIDs.suffix(3)))
        #expect(second.nextCursor == nil)

        #expect(server.recordQueries == [
            ["game": "catan", "limit": "2"],
            ["game": "catan", "limit": "3", "cursor": cursor],
        ])
    }

    @Test("Loading more goes past 500 records")
    func loadsPastFiveHundred() async {
        let server = FakeRecordsServer(recordCount: 620)
        let store = await makeStore(server)
        #expect(store.records.count == 50)
        #expect(!store.allRecordsLoaded)

        // Bounded so a paging bug fails the test instead of hanging it.
        for _ in 0..<10 where !store.allRecordsLoaded { await store.loadMoreRecords() }

        #expect(store.allRecordsLoaded)
        #expect(store.records.map(\.id) == server.recordIDs)
    }

    @Test("Adding and deleting between pages neither skips nor repeats")
    func localChangesBetweenPages() async throws {
        let server = FakeRecordsServer(recordCount: 120)
        let store = await makeStore(server)

        store.prependRecord(server.addNewest())
        // The record the cursor points at.
        let boundary = try #require(store.records.last)
        let deleted = await store.deleteRecord(id: boundary.id)
        #expect(deleted == nil)

        await store.loadMoreRecords()
        #expect(store.allRecordsLoaded)
        #expect(store.records.count == 120)
        #expect(store.records.map(\.id) == server.recordIDs)
    }

    @Test("A page that lands after a refresh is discarded, and paging continues")
    func refreshWhileLoadingMore() async throws {
        let server = FakeRecordsServer(recordCount: 120)
        let store = await makeStore(server)

        server.holdNextRecordsResponse()
        let load = Task { await store.loadMoreRecords() }
        try await server.waitUntilHeld()
        _ = server.addNewest()
        await store.refreshRecords()
        server.release()
        await load.value
        #expect(store.records.map(\.id) == Array(server.recordIDs.prefix(50)))
        #expect(!store.isLoadingMoreRecords)

        await store.loadMoreRecords()
        #expect(store.records.map(\.id) == server.recordIDs)
    }

    @Test("A record deleted while its page is loading stays deleted")
    func deleteWhileLoadingMore() async throws {
        let server = FakeRecordsServer(recordCount: 80)
        let store = await makeStore(server)
        let doomed = server.recordIDs[60]

        server.holdNextRecordsResponse()
        let load = Task { await store.loadMoreRecords() }
        try await server.waitUntilHeld()
        let deleted = await store.deleteRecord(id: doomed)
        #expect(deleted == nil)
        server.release()
        await load.value

        #expect(store.records.count == 79)
        #expect(!store.records.contains { $0.id == doomed })
    }

    @Test("A record created while a refresh is loading is kept")
    func createWhileRefreshing() async throws {
        let server = FakeRecordsServer(recordCount: 60)
        let store = await makeStore(server)

        server.holdNextRecordsResponse()
        let refresh = Task { await store.refreshRecords() }
        try await server.waitUntilHeld()
        let created = server.addNewest()
        store.prependRecord(created)
        server.release()
        await refresh.value

        #expect(store.records.map(\.id) == Array(server.recordIDs.prefix(51)))
        await store.refreshRecords()
        #expect(store.records.map(\.id) == Array(server.recordIDs.prefix(50)))
    }

    @Test("Responses that land after sign-out are dropped", arguments: [true, false])
    func signOutWhileLoading(refreshing: Bool) async throws {
        let server = FakeRecordsServer(recordCount: 120)
        let store = await makeStore(server)

        server.holdNextRecordsResponse()
        let load = Task {
            if refreshing { await store.refreshRecords() } else { await store.loadMoreRecords() }
        }
        try await server.waitUntilHeld()
        await store.attach(session: nil)
        server.release()
        await load.value

        #expect(store.records.isEmpty)
    }

    // MARK: - Helpers

    private func makeAPI(_ server: FakeRecordsServer) -> APIClient {
        RecordsPagingURLProtocol.server = server
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [RecordsPagingURLProtocol.self]
        return APIClient(session: URLSession(configuration: configuration), tokenProvider: { "test-token" })
    }

    /// A signed-in store with the first page loaded. The random user id keeps it
    /// clear of any snapshot on disk.
    private func makeStore(_ server: FakeRecordsServer) async -> UserDataStore {
        let store = UserDataStore(
            api: makeAPI(server),
            snapshots: SnapshotCache(directory: FileManager.default.temporaryDirectory.appending(path: "paging-\(UUID().uuidString)")),
        )
        await store.attach(session: AuthSession(
            token: "test-token",
            expiresAt: Date().addingTimeInterval(3600),
            user: AppUser(id: UUID(), email: nil, displayName: nil),
        ))
        return store
    }
}

/// In-memory stand-in for the server's keyset paging. A response is computed when
/// the request arrives, so holding one reproduces a stale reply.
private final class FakeRecordsServer: @unchecked Sendable {
    struct Reply: Sendable {
        var status = 200
        var headers: [String: String] = [:]
        var body = Data("[]".utf8)
    }

    struct NeverHeld: Error {}

    private let lock = NSLock()
    // All below guarded by `lock`. Rows are newest first with descending sequence.
    private var rows: [(sequence: Int, record: GameRecord)]
    private var queries: [[String: String]] = []
    private var shouldHoldNext = false
    private var heldDelivery: (@Sendable () -> Void)?

    init(recordCount: Int) {
        rows = (0..<recordCount).reversed().map { (sequence: $0, record: FakeRecordsServer.makeRecord(sequence: $0)) }
    }

    var recordIDs: [UUID] { lock.withLock { rows.map(\.record.id) } }
    var recordQueries: [[String: String]] { lock.withLock { queries } }

    func addNewest() -> GameRecord {
        lock.withLock {
            let sequence = (rows.first?.sequence ?? 0) + 1
            let record = Self.makeRecord(sequence: sequence)
            rows.insert((sequence: sequence, record: record), at: 0)
            return record
        }
    }

    func holdNextRecordsResponse() {
        lock.withLock { shouldHoldNext = true }
    }

    func waitUntilHeld() async throws {
        for _ in 0..<1000 {
            if lock.withLock({ heldDelivery != nil }) { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw NeverHeld()
    }

    func release() {
        let deliver = lock.withLock {
            defer { heldDelivery = nil }
            return heldDelivery
        }
        deliver?()
    }

    func handle(_ request: URLRequest, deliver: @escaping @Sendable (Reply) -> Void) {
        guard let url = request.url else { return deliver(Reply(status: 400)) }
        if request.httpMethod == "DELETE" {
            lock.withLock { rows.removeAll { $0.record.id.uuidString == url.lastPathComponent } }
            return deliver(Reply(status: 204, body: Data()))
        }
        guard url.path == "/api/records" else { return deliver(Reply()) }

        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let query = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        let reply: Reply? = lock.withLock {
            queries.append(query)
            let reply = page(cursor: query["cursor"], limit: Int(query["limit"] ?? "") ?? 100)
            guard shouldHoldNext else { return reply }
            shouldHoldNext = false
            heldDelivery = { deliver(reply) }
            return nil
        }
        if let reply { deliver(reply) }
    }

    /// Call with `lock` held.
    private func page(cursor: String?, limit: Int) -> Reply {
        let before: Int = cursor.flatMap { Int($0.dropFirst("before-".count)) } ?? Int.max
        let remaining = rows.filter { $0.sequence < before }
        let page = remaining.prefix(min(limit, 500))
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        guard let body = try? encoder.encode(page.map(\.record)) else { return Reply(status: 500) }
        var headers = ["Content-Type": "application/json"]
        if remaining.count > page.count, let last = page.last {
            headers["X-Next-Cursor"] = "before-\(last.sequence)"
        }
        return Reply(headers: headers, body: body)
    }

    private static func makeRecord(sequence: Int) -> GameRecord {
        GameRecord(
            id: UUID(), game: "catan", yearPublished: nil, variants: [], date: "2026-04-19",
            playerCount: 0, winners: [], notes: nil, players: [],
            // Whole groups share a timestamp: the client must not rely on it.
            createdAt: Date(timeIntervalSince1970: TimeInterval(1_776_000_000 + sequence / 10)),
        )
    }
}

private final class RecordsPagingURLProtocol: URLProtocol, @unchecked Sendable {
    /// Set by each test before it sends a request; the suite is serialized.
    nonisolated(unsafe) static var server: FakeRecordsServer?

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
