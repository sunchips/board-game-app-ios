import Foundation

/// Network client. The bearer token is read from Keychain on each request so
/// the client stays stateless — `AuthStore` owns the source of truth.
actor APIClient {
    static let shared = APIClient()

    private let session: URLSession
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private let tokenProvider: @Sendable () -> String?

    init(
        session: URLSession = .shared,
        tokenProvider: @escaping @Sendable () -> String? = APIClient.defaultTokenProvider,
    ) {
        self.session = session
        self.tokenProvider = tokenProvider
        self.encoder = {
            let e = JSONEncoder()
            e.keyEncodingStrategy = .convertToSnakeCase
            e.dateEncodingStrategy = .iso8601
            e.outputFormatting = [.sortedKeys]
            return e
        }()
        self.decoder = {
            let d = JSONDecoder()
            d.keyDecodingStrategy = .convertFromSnakeCase
            d.dateDecodingStrategy = .iso8601
            return d
        }()
    }

    // MARK: - Auth

    func signInWithApple(_ body: AppleAuthRequest) async throws -> AuthResponse {
        var request = buildRequest(path: "/api/auth/apple", requiresAuth: false)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await send(request: request)
    }

    /// Permanently deletes the signed-in account and everything it owns. The
    /// optional Apple code lets the server revoke Sign in with Apple too.
    func deleteAccount(authorizationCode: String?) async throws {
        var request = buildRequest(path: "/api/account")
        request.httpMethod = "DELETE"
        if let authorizationCode {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(["authorization_code": authorizationCode])
        }
        try await sendNoContent(request: request)
    }

    // MARK: - Games / records

    /// The raw body, because `CatalogStore` keeps it on disk as it came.
    func gameCatalogData() async throws -> Data {
        try await execute(request: buildRequest(path: "/api/games")).0
    }

    func listRecords(game: String? = nil, limit: Int = 100) async throws -> [GameRecord] {
        var items: [URLQueryItem] = [.init(name: "limit", value: String(limit))]
        if let game, !game.isEmpty { items.append(.init(name: "game", value: game)) }
        return try await send(request: buildRequest(path: "/api/records", query: items))
    }

    /// One page of records, newest first. Pass the previous page's `nextCursor`
    /// to continue after it, or nil to start from the newest record.
    func listRecordsPage(game: String? = nil, cursor: String? = nil, limit: Int = 100) async throws -> RecordsPage {
        var items: [URLQueryItem] = [.init(name: "limit", value: String(limit))]
        if let game, !game.isEmpty { items.append(.init(name: "game", value: game)) }
        if let cursor { items.append(.init(name: "cursor", value: cursor)) }
        let (data, http) = try await execute(request: buildRequest(path: "/api/records", query: items))
        return RecordsPage(
            records: try decode(data, from: http),
            nextCursor: http.value(forHTTPHeaderField: "X-Next-Cursor"),
        )
    }

    func getRecord(id: UUID) async throws -> GameRecord {
        try await send(request: buildRequest(path: "/api/records/\(id.uuidString)"))
    }

    /// Repeating a call with the same `idempotencyKey` returns the record the
    /// first one created. `sessionToken` pins the request to that session rather
    /// than whichever is current by the time it is sent.
    func createRecord(
        _ body: RecordDraft,
        idempotencyKey: UUID,
        sessionToken: String,
    ) async throws -> GameRecord {
        var request = buildRequest(path: "/api/records", requiresAuth: false)
        request.httpMethod = "POST"
        request.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        request.setValue(idempotencyKey.uuidString, forHTTPHeaderField: "Idempotency-Key")
        // The user may be waiting, and giving up early is harmless here.
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await send(request: request)
    }

    func updateRecord(id: UUID, body: RecordDraft, sessionToken: String? = nil) async throws -> GameRecord {
        var request = buildRequest(path: "/api/records/\(id.uuidString)")
        request.httpMethod = "PUT"
        if let sessionToken {
            request.setValue("Bearer \(sessionToken)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await send(request: request)
    }

    func deleteRecord(id: UUID) async throws {
        var request = buildRequest(path: "/api/records/\(id.uuidString)")
        request.httpMethod = "DELETE"
        try await sendNoContent(request: request)
    }

    // MARK: - Stats

    /// Computed by the server over every record the user has, or only those of
    /// one game slug.
    func getStats(game: String? = nil) async throws -> Stats {
        var items: [URLQueryItem] = []
        if let game, !game.isEmpty { items.append(.init(name: "game", value: game)) }
        return try await send(request: buildRequest(path: "/api/stats", query: items))
    }

    // MARK: - Saved players

    func listSavedPlayers() async throws -> [SavedPlayer] {
        try await send(request: buildRequest(path: "/api/players"))
    }

    func createSavedPlayer(_ body: SavedPlayerDraft) async throws -> SavedPlayer {
        var request = buildRequest(path: "/api/players")
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await send(request: request)
    }

    func updateSavedPlayer(id: UUID, body: SavedPlayerDraft) async throws -> SavedPlayer {
        var request = buildRequest(path: "/api/players/\(id.uuidString)")
        request.httpMethod = "PUT"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(body)
        return try await send(request: request)
    }

    func deleteSavedPlayer(id: UUID) async throws {
        var request = buildRequest(path: "/api/players/\(id.uuidString)")
        request.httpMethod = "DELETE"
        try await sendNoContent(request: request)
    }

    // MARK: - Internals

    private func buildRequest(
        path: String,
        query: [URLQueryItem] = [],
        requiresAuth: Bool = true,
    ) -> URLRequest {
        var components = URLComponents(url: AppConfig.baseURL.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if requiresAuth, let token = tokenProvider() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private func send<T: Decodable & Sendable>(request: URLRequest) async throws -> T {
        let (data, http) = try await execute(request: request)
        return try decode(data, from: http)
    }

    private func decode<T: Decodable>(_ data: Data, from http: HTTPURLResponse) throws -> T {
        do {
            return try decoder.decode(T.self, from: data)
        } catch {
            throw APIError(
                status: http.statusCode, error: "Decode",
                message: "Could not parse response: \(error.localizedDescription)",
                violations: [],
            )
        }
    }

    private func sendNoContent(request: URLRequest) async throws {
        _ = try await execute(request: request)
    }

    private func execute(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw APIError(status: -1, error: "Transport", message: error.localizedDescription, violations: [])
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.transport }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401, Self.usedCurrentSession(request, currentToken: tokenProvider()) {
                // Server rejected our session token — burn it so the UI falls
                // back to the login screen on the next observation.
                await MainActor.run { NotificationCenter.default.post(name: .apiSessionExpired, object: nil) }
            }
            if let apiError = try? decoder.decode(APIError.self, from: data) {
                throw apiError
            }
            throw APIError(
                status: http.statusCode,
                error: HTTPURLResponse.localizedString(forStatusCode: http.statusCode),
                message: String(data: data, encoding: .utf8) ?? "Request failed",
                violations: [],
            )
        }
        return (data, http)
    }

    /// False for unauthenticated requests, and for a late reply to a previous
    /// session's request, which must not sign out whoever is signed in now.
    static func usedCurrentSession(_ request: URLRequest, currentToken: String?) -> Bool {
        guard let sent = request.value(forHTTPHeaderField: "Authorization") else { return false }
        guard let currentToken else { return true }
        return sent == "Bearer \(currentToken)"
    }

    /// Default token lookup reads Keychain directly so the shared client stays
    /// sync with wherever AuthStore last persisted.
    @Sendable static func defaultTokenProvider() -> String? {
        guard let raw = KeychainStore.read("session"),
              let data = raw.data(using: .utf8)
        else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let session = try? decoder.decode(AuthSession.self, from: data),
              !session.isExpired
        else { return nil }
        return session.token
    }
}
