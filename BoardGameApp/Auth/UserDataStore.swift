import Foundation
import Observation

/// Single source of truth for the signed-in user's content. `AuthStore` calls
/// `hydrate()` the moment a session lands. Players and records are fetched
/// in parallel via independent endpoints — each surface updates as its data
/// arrives, so the slower tail call (usually records) doesn't gate the other.
/// Pull-to-refresh on either tab uses the same per-section refresh method.
///
/// A disk snapshot mirrors the in-memory state so the next cold launch can
/// render the tabs immediately from cache while the network catches up.
/// Cache is per-user (keyed by AuthSession.user.id) and is cleared on sign-out.
@MainActor
@Observable
final class UserDataStore {
    var players: [SavedPlayer] = []
    var records: [GameRecord] = []
    /// First page only; older records load on demand via `loadMoreRecords()`.
    /// Set true once a page comes back short of the page size.
    private(set) var allRecordsLoaded: Bool = false
    var isHydratingPlayers: Bool = false
    var isHydratingRecords: Bool = false
    var isLoadingMoreRecords: Bool = false
    var errorMessage: String?

    /// Last persisted snapshot wall-clock time. Views can show it as a
    /// "Last updated …" footer if they want.
    private(set) var snapshotLoadedAt: Date?

    /// True while either bucket is filling. Used by views that want a single
    /// "anything-loading" indicator (e.g. a toolbar spinner).
    var isHydrating: Bool { isHydratingPlayers || isHydratingRecords }

    /// Wall-clock of last successful refresh per bucket. Views can use these
    /// to gate background refreshes on tab reappearance (skip if recent).
    private(set) var playersLastLoadedAt: Date?
    private(set) var recordsLastLoadedAt: Date?

    /// Initial fetch size — small enough to render fast on a cold session,
    /// large enough that most users never hit "Load more".
    private static let initialRecordsPageSize = 50
    /// Subsequent page size when loading more.
    private static let recordsPageSize = 100

    private var session: AuthSession?
    /// Changes whenever a session starts or ends. Async work captures it before
    /// awaiting and drops its result if it no longer matches, so one user's
    /// late response can't land in another user's (or a signed-out) store.
    private(set) var sessionGeneration = 0

    private let api: APIClient
    private let snapshots: SnapshotCache

    init(api: APIClient = .shared, snapshots: SnapshotCache = SnapshotCache()) {
        self.api = api
        self.snapshots = snapshots
    }

    func attach(session: AuthSession?) async {
        guard let session else {
            clear()
            return
        }
        resetState()
        self.session = session
        snapshots.removeAll(except: session.user.id)
        // Restore cached state synchronously first so the tabs render
        // immediately on relaunch instead of waiting on the network.
        loadSnapshot(for: session.user.id)
        await hydrate()
    }

    /// End the session: forget everything in memory and on disk. Synchronous so
    /// nothing is left behind by the time sign-out returns.
    func clear() {
        session = nil
        resetState()
        snapshots.removeAll()
    }

    private func resetState() {
        sessionGeneration += 1
        players = []
        records = []
        allRecordsLoaded = false
        errorMessage = nil
        playersLastLoadedAt = nil
        recordsLastLoadedAt = nil
        snapshotLoadedAt = nil
        isHydratingPlayers = false
        isHydratingRecords = false
        isLoadingMoreRecords = false
    }

    /// Kick off both fetches in parallel. Each tab observes its own loading
    /// flag and array independently, so the UI fills incrementally — the
    /// faster response paints first and the screen never sits empty waiting
    /// on the slower one.
    func hydrate() async {
        guard session != nil else { return }
        errorMessage = nil
        async let players: Void = refreshPlayers()
        async let records: Void = refreshRecords()
        _ = await (players, records)
    }

    func refreshPlayers() async {
        guard session != nil else { return }
        let generation = sessionGeneration
        isHydratingPlayers = true
        defer { if generation == sessionGeneration { isHydratingPlayers = false } }
        do {
            let fetched = try await api.listSavedPlayers()
            guard generation == sessionGeneration else { return }
            players = fetched.sorted { $0.name.lowercased() < $1.name.lowercased() }
            playersLastLoadedAt = Date()
            saveSnapshot()
        } catch let apiError as APIError {
            guard generation == sessionGeneration else { return }
            errorMessage = apiError.errorDescription
        } catch {
            guard generation == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    func refreshRecords(game: String? = nil) async {
        guard session != nil else { return }
        let generation = sessionGeneration
        isHydratingRecords = true
        defer { if generation == sessionGeneration { isHydratingRecords = false } }
        do {
            let limit = Self.initialRecordsPageSize
            let fetched = try await api.listRecords(game: game, limit: limit)
            guard generation == sessionGeneration else { return }
            records = fetched
            allRecordsLoaded = fetched.count < limit
            recordsLastLoadedAt = Date()
            saveSnapshot()
        } catch let apiError as APIError {
            guard generation == sessionGeneration else { return }
            errorMessage = apiError.errorDescription
        } catch {
            guard generation == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Append the next page of older records. Triggered by the bottom-of-list
    /// sentinel in RecordsListView. No-op if we've already loaded everything
    /// or another page fetch is in flight.
    func loadMoreRecords() async {
        guard !isLoadingMoreRecords, !allRecordsLoaded, session != nil else { return }
        let generation = sessionGeneration
        isLoadingMoreRecords = true
        defer { if generation == sessionGeneration { isLoadingMoreRecords = false } }
        do {
            // The server doesn't support keyset pagination yet, so we ask for
            // the running total + one page and slice off what we already have.
            // Cheap until the user has thousands of records, at which point
            // server-side pagination becomes worth adding.
            let want = records.count + Self.recordsPageSize
            let fetched = try await api.listRecords(game: nil, limit: want)
            guard generation == sessionGeneration else { return }
            allRecordsLoaded = fetched.count < want
            records = fetched
        } catch let apiError as APIError {
            guard generation == sessionGeneration else { return }
            errorMessage = apiError.errorDescription
        } catch {
            guard generation == sessionGeneration else { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Local mutations that mirror successful API writes

    func upsert(player: SavedPlayer) {
        if let idx = players.firstIndex(where: { $0.id == player.id }) {
            players[idx] = player
        } else {
            players.append(player)
        }
        players.sort { $0.name.lowercased() < $1.name.lowercased() }
    }

    func remove(playerID: UUID) {
        players.removeAll { $0.id == playerID }
    }

    func prependRecord(_ record: GameRecord) {
        records.insert(record, at: 0)
    }

    func replaceRecord(_ record: GameRecord) {
        if let idx = records.firstIndex(where: { $0.id == record.id }) {
            records[idx] = record
        } else {
            // Edge case: editing a record we don't currently have locally.
            // Prepend so the user sees their change immediately.
            records.insert(record, at: 0)
        }
    }

    func remove(recordID: UUID) {
        records.removeAll { $0.id == recordID }
    }

    /// API call + local prune in one place so the views don't have to
    /// coordinate. Returns `true` on success, `false` on failure (and surfaces
    /// the error via `errorMessage`). Idempotent server-side — a 404 means the
    /// row was already gone, which we treat as success for the local store.
    @discardableResult
    func deleteRecord(id: UUID) async -> Bool {
        let generation = sessionGeneration
        do {
            try await api.deleteRecord(id: id)
            guard generation == sessionGeneration else { return true }
            remove(recordID: id)
            saveSnapshot()
            return true
        } catch let apiError as APIError {
            guard generation == sessionGeneration else { return false }
            if apiError.status == 404 {
                remove(recordID: id)
                saveSnapshot()
                return true
            }
            errorMessage = apiError.errorDescription ?? "Couldn't delete record"
            return false
        } catch {
            guard generation == sessionGeneration else { return false }
            errorMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Snapshot persistence

    private struct Snapshot: Codable {
        let players: [SavedPlayer]
        let records: [GameRecord]
        let savedAt: Date
    }

    nonisolated private static let snapshotEncoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    nonisolated private static let snapshotDecoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    private func loadSnapshot(for userID: UUID) {
        guard let data = snapshots.load(for: userID),
              let snapshot = try? Self.snapshotDecoder.decode(Snapshot.self, from: data)
        else { return }
        // Don't clobber fresh state if hydrate already landed.
        if players.isEmpty { players = snapshot.players }
        if records.isEmpty { records = snapshot.records }
        snapshotLoadedAt = snapshot.savedAt
    }

    private func saveSnapshot() {
        guard let userID = session?.user.id else { return }
        let snapshot = Snapshot(players: players, records: records, savedAt: Date())
        // Fire-and-forget: encoded and written off the main actor.
        snapshots.save(for: userID) { try? Self.snapshotEncoder.encode(snapshot) }
    }
}
