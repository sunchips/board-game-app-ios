import Foundation
import Testing
@testable import BoardGameApp

@Suite("Pending games", .serialized)
@MainActor
struct PendingGamesTests {
    private let directory: URL
    private let files: UserFiles
    private let api: APIClient
    private let userData: UserDataStore
    private let store: PendingGamesStore

    init() {
        StubServer.reset()
        directory = FileManager.default.temporaryDirectory.appending(path: "pending-\(UUID().uuidString)")
        files = UserFiles(folder: "PendingGames", in: directory)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubServer.self]
        api = APIClient(session: URLSession(configuration: configuration), tokenProvider: { "current" })
        userData = UserDataStore(api: api, snapshots: SnapshotCache(directory: nil))
        store = PendingGamesStore(api: api, files: files, userData: userData)
    }

    /// The store as it would be after the app was closed and opened again.
    private func relaunchedStore() -> PendingGamesStore {
        PendingGamesStore(api: api, files: files, userData: userData)
    }

    // MARK: - Submitting

    @Test("An accepted game becomes a record and leaves nothing behind")
    func saved() async {
        let user = makeSession()
        await store.attach(session: user).value

        let outcome = await store.submit(id: UUID(), draft: makeDraft("a"))

        #expect(outcome == .saved(StubServer.records[0]))
        #expect(store.games.isEmpty)
        #expect(userData.records.map(\.notes) == ["a"])
        #expect(files.load(for: user.user.id).isEmpty)
    }

    @Test("Without a server, games are kept, survive a relaunch and upload in order", arguments: [-1, 500, 503, 401])
    func queuedAndSyncedInOrder(failure: Int) async {
        let user = makeSession()
        await store.attach(session: user).value
        StubServer.failure = failure

        #expect(await store.submit(id: UUID(), draft: makeDraft("a")) == .queued)
        #expect(await store.submit(id: UUID(), draft: makeDraft("b")) == .queued)
        #expect(store.games.map(\.draft.notes) == ["a", "b"])

        StubServer.failure = nil
        let relaunched = relaunchedStore()
        await relaunched.attach(session: user).value

        #expect(relaunched.games.isEmpty)
        #expect(StubServer.records.map(\.notes) == ["a", "b"])
        #expect(userData.records.map(\.notes) == ["b", "a"])
    }

    @Test("A refused new game goes back to the form instead of the queue")
    func rejected() async {
        let user = makeSession()
        await store.attach(session: user).value
        StubServer.failure = 400

        let outcome = await store.submit(id: UUID(), draft: makeDraft("a"))

        #expect(outcome == .rejected(message: "refused"))
        #expect(store.games.isEmpty)
        #expect(files.load(for: user.user.id).isEmpty)
    }

    // MARK: - Retrying

    @Test("A create whose response was lost is not duplicated")
    func lostResponse() async {
        await store.attach(session: makeSession()).value
        StubServer.losesResponses = true
        #expect(await store.submit(id: UUID(), draft: makeDraft("a")) == .queued)
        #expect(StubServer.records.count == 1)

        StubServer.losesResponses = false
        await store.sync()

        #expect(store.games.isEmpty)
        #expect(StubServer.records.count == 1)
        #expect(userData.records.count == 1)
    }

    @Test("An edit made after a lost response still reaches the server")
    func editAfterLostResponse() async {
        await store.attach(session: makeSession()).value
        let id = UUID()
        StubServer.losesResponses = true
        _ = await store.submit(id: id, draft: makeDraft("before"))
        StubServer.losesResponses = false

        let outcome = await store.submit(id: id, draft: makeDraft("after"))

        #expect(outcome == .saved(StubServer.records[0]))
        #expect(StubServer.records.map(\.notes) == ["after"])
    }

    @Test("A queued game the server refuses stays, isn't resent, and can be fixed")
    func refusedWhileSyncing() async {
        await store.attach(session: makeSession()).value
        let id = UUID()
        StubServer.failure = -1
        _ = await store.submit(id: id, draft: makeDraft("bad"))
        _ = await store.submit(id: UUID(), draft: makeDraft("good"))

        StubServer.failure = nil
        StubServer.refusedNotes = "bad"
        await store.sync()
        // The refused game doesn't hold up the one behind it.
        #expect(store.games.map(\.rejection) == ["refused"])
        #expect(StubServer.records.map(\.notes) == ["good"])

        let requests = StubServer.requestCount
        await store.sync()
        #expect(StubServer.requestCount == requests)

        #expect(await store.submit(id: id, draft: makeDraft("bad")) == .rejected(message: "refused"))
        #expect(store.games.count == 1)

        guard case .saved = await store.submit(id: id, draft: makeDraft("fixed")) else {
            Issue.record("The fixed game was not saved")
            return
        }
        #expect(store.games.isEmpty)
        #expect(StubServer.records.map(\.notes) == ["good", "fixed"])
    }

    @Test("Overlapping syncs send each game once")
    func overlappingSyncs() async {
        await store.attach(session: makeSession()).value
        StubServer.failure = -1
        _ = await store.submit(id: UUID(), draft: makeDraft("a"))
        StubServer.failure = nil
        let before = StubServer.requestCount

        async let first: Void = store.sync()
        async let second: Void = store.sync()
        _ = await (first, second)

        #expect(StubServer.createCount(after: before) == 1)
        #expect(store.games.isEmpty)
    }

    // MARK: - Editing and deleting

    @Test("A game open for editing isn't uploaded until the edit ends")
    func heldWhileEditing() async {
        await store.attach(session: makeSession()).value
        let id = UUID()
        StubServer.failure = -1
        _ = await store.submit(id: id, draft: makeDraft("a"))
        StubServer.failure = nil

        #expect(store.beginEditing(id))
        await store.sync()
        #expect(store.games.count == 1)

        store.endEditing()
        await store.sync()
        #expect(store.games.isEmpty)
        #expect(!store.beginEditing(id))
    }

    @Test("A deleted game is never uploaded")
    func deleted() async {
        let user = makeSession()
        await store.attach(session: user).value
        let id = UUID()
        StubServer.failure = -1
        _ = await store.submit(id: id, draft: makeDraft("a"))
        StubServer.failure = nil

        store.delete(id)
        await store.sync()

        #expect(StubServer.records.isEmpty)
        #expect(files.load(for: user.user.id).isEmpty)
    }

    @Test("The edit form starts from the pending game and its rejection")
    func editForm() {
        var pending = PendingGame(id: UUID(), savedAt: .now, sequence: 1, draft: makeDraft("a"))
        pending.rejection = "refused"
        let model = CreateRecordViewModel(game: GameCatalog.catan, pending: pending)
        #expect(model.submissionID == pending.id)
        #expect(model.isEditingPendingGame)
        #expect(model.errorMessage == "refused")
        #expect(model.notes == "a")
        #expect(model.players.map(\.name) == ["Ann"])
    }

    // MARK: - Users

    @Test("Games wait for their own user and are sent with that user's token")
    func perUser() async {
        let ann = makeSession(token: "ann")
        let bo = makeSession(token: "bo")
        await store.attach(session: ann).value
        StubServer.failure = -1
        _ = await store.submit(id: UUID(), draft: makeDraft("ann's"))
        StubServer.failure = nil

        store.detach()
        #expect(store.games.isEmpty)
        await store.attach(session: bo).value
        #expect(store.games.isEmpty)
        #expect(StubServer.records.isEmpty)

        await store.attach(session: ann).value
        #expect(StubServer.records.map(\.notes) == ["ann's"])
        #expect(StubServer.lastToken == "Bearer ann")
    }

    @Test("An expired session is not used")
    func expiredSession() async {
        let id = UUID()
        await store.attach(session: makeSession(userID: id, expiresIn: -1)).value
        #expect(await store.submit(id: UUID(), draft: makeDraft("a")) == .queued)
        #expect(StubServer.requestCount == 0)

        await store.attach(session: makeSession(userID: id)).value
        #expect(StubServer.records.count == 1)
    }

    @Test("Purging removes one user's queue only")
    func purge() async {
        let ann = makeSession()
        let bo = makeSession()
        StubServer.failure = -1
        for user in [ann, bo] {
            await store.attach(session: user).value
            _ = await store.submit(id: UUID(), draft: makeDraft("a"))
        }

        store.purgeQueue(for: bo.user.id)

        #expect(store.games.isEmpty)
        #expect(files.load(for: bo.user.id).isEmpty)
        #expect(files.load(for: ann.user.id).count == 1)
    }

    @Test("Signing out keeps the queue, deleting the account removes it")
    func authStore() async {
        let user = makeSession()
        let auth = AuthStore(
            userData: userData,
            drafts: DraftStore(files: UserFiles(folder: "Drafts", in: directory)),
            pendingGames: store,
            sessionKey: "test-\(UUID().uuidString)",
        )
        auth.begin(user)
        StubServer.failure = -1
        _ = await store.submit(id: UUID(), draft: makeDraft("a"))

        auth.signOut()
        #expect(store.games.isEmpty)
        #expect(files.load(for: user.user.id).count == 1)

        auth.begin(user)
        #expect(store.games.count == 1)
        auth.finishAccountDeletion(of: user.user.id)
        #expect(store.games.isEmpty)
        #expect(files.load(for: user.user.id).isEmpty)
    }

    // MARK: - Errors

    @Test("Which failures keep a game in the queue", arguments: [
        (-1, UploadFailure.tryAllLater),
        (401, .tryAllLater),
        (429, .tryAllLater),
        (503, .tryAllLater),
        (500, .tryThisLater),
        (201, .tryThisLater),
        (400, .rejected(message: "m")),
        (404, .rejected(message: "m")),
    ] as [(Int, UploadFailure)])
    func classification(status: Int, expected: UploadFailure) {
        #expect(UploadFailure(APIError(status: status, error: "e", message: "m", violations: [])) == expected)
    }
}

private func makeSession(
    userID: UUID = UUID(),
    token: String = "token",
    expiresIn: TimeInterval = 3600,
) -> AuthSession {
    AuthSession(
        token: token,
        expiresAt: Date().addingTimeInterval(expiresIn),
        user: AppUser(id: userID, email: nil, displayName: nil),
    )
}

private func makeDraft(_ notes: String) -> RecordDraft {
    RecordDraft(
        game: "catan",
        variants: [],
        yearPublished: 1995,
        date: "2026-04-19",
        playerCount: 1,
        winners: [0],
        notes: notes,
        players: [
            PlayerDraft(
                name: "Ann",
                email: nil,
                identity: "red",
                team: nil,
                eliminated: nil,
                endState: ["settlements": .integer(3)],
                savedPlayerID: nil,
            ),
        ],
    )
}

/// A records API with the server's `Idempotency-Key` behaviour and switchable
/// failures. Other endpoints answer with an empty list.
private final class StubServer: URLProtocol, @unchecked Sendable {
    private struct State {
        var records: [GameRecord] = []
        var recordIDs: [String: UUID] = [:]
        var requests: [String] = []
        var lastToken: String?
        /// Status to fail with; -1 is a failed connection.
        var failure: Int?
        /// Handle creates, but fail the connection before answering.
        var losesResponses = false
        var refusedNotes: String?
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = State()

    static func reset() { lock.withLock { state = State() } }

    static var records: [GameRecord] { lock.withLock { state.records } }
    static var lastToken: String? { lock.withLock { state.lastToken } }
    static var requestCount: Int { lock.withLock { state.requests.count } }
    static func createCount(after start: Int) -> Int {
        lock.withLock { state.requests.dropFirst(start).filter { $0 == "POST" }.count }
    }
    static var failure: Int? {
        get { lock.withLock { state.failure } }
        set { lock.withLock { state.failure = newValue } }
    }
    static var losesResponses: Bool {
        get { lock.withLock { state.losesResponses } }
        set { lock.withLock { state.losesResponses = newValue } }
    }
    static var refusedNotes: String? {
        get { lock.withLock { state.refusedNotes } }
        set { lock.withLock { state.refusedNotes = newValue } }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        guard method != "GET" else { return answer(200, Data("[]".utf8)) }
        let body = Self.body(of: request)
        let (status, data) = Self.lock.withLock { Self.handle(request, method: method, body: body) }
        if status == -1 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
        } else {
            answer(status, data)
        }
    }

    /// Call with the lock held.
    private static func handle(_ request: URLRequest, method: String, body: Data) -> (Int, Data) {
        state.requests.append(method)
        state.lastToken = request.value(forHTTPHeaderField: "Authorization")
        if let failure = state.failure { return (failure, refusal(failure)) }

        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let input = try? decoder.decode(Input.self, from: body) else { return (400, refusal(400)) }

        let record: GameRecord
        if method == "POST" {
            guard let key = request.value(forHTTPHeaderField: "Idempotency-Key") else { return (400, refusal(400)) }
            if let original = state.records.first(where: { $0.id == state.recordIDs[key] }) {
                record = original
            } else if input.notes == state.refusedNotes {
                return (400, refusal(400))
            } else {
                record = input.record(id: UUID())
                state.recordIDs[key] = record.id
                state.records.append(record)
            }
        } else {
            guard let index = state.records.firstIndex(where: { $0.id.uuidString == request.url?.lastPathComponent })
            else { return (404, refusal(404)) }
            record = input.record(id: state.records[index].id)
            state.records[index] = record
        }
        if state.losesResponses { return (-1, Data()) }

        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        return (method == "POST" ? 201 : 200, (try? encoder.encode(record)) ?? Data())
    }

    private struct Input: Decodable {
        let game: String
        let date: String
        let notes: String?

        func record(id: UUID) -> GameRecord {
            GameRecord(
                id: id, game: game, yearPublished: nil, variants: [], date: date, playerCount: 0,
                winners: [], notes: notes, players: [], createdAt: Date(timeIntervalSince1970: 0),
            )
        }
    }

    private static func refusal(_ status: Int) -> Data {
        Data(#"{"status":\#(status),"error":"e","message":"refused","violations":[]}"#.utf8)
    }

    private func answer(_ status: Int, _ data: Data) {
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status, httpVersion: nil,
            headerFields: ["Content-Type": "application/json"],
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands request bodies to URLProtocol as a stream.
    private static func body(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            guard count > 0 else { return data }
            data.append(contentsOf: buffer[0..<count])
        }
    }
}
