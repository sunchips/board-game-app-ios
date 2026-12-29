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
    /// True once the server reports there is no page after the last one loaded.
    private(set) var allRecordsLoaded: Bool = false
    var isHydratingPlayers: Bool = false
    var isHydratingRecords: Bool = false
    var isLoadingMoreRecords: Bool = false
    var errorMessage: String?
    /// Why older records couldn't be loaded. While set, the list offers a retry
    /// instead of loading on scroll.
    private(set) var loadMoreRecordsError: String?
    /// The Records tab's single-game list, paged independently of `records`.
    let filteredRecords: FilteredRecordsStore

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

    /// Where the next older page starts. Nil until a first page has loaded this
    /// session (records may still be showing from the snapshot) and after the last.
    @ObservationIgnored private var nextRecordsCursor: String?
    /// Bumped whenever `records` restarts from a first page or is cleared, so an
    /// older-page response that was in flight at that moment can be discarded.
    @ObservationIgnored private var recordsGeneration = 0
    /// Records deleted this session. A response already in flight when the delete
    /// happened may still contain them.
    @ObservationIgnored private var deletedRecordIDs: Set<UUID> = []
    /// Records created since the latest refresh started. That refresh's response
    /// may predate them.
    @ObservationIgnored private var recordIDsCreatedSinceRefresh: Set<UUID> = []
    /// Same for edits: a page in flight may carry the version before the edit.
    @ObservationIgnored private var recordsEditedSinceRefresh: [UUID: GameRecord] = [:]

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
        filteredRecords = FilteredRecordsStore(api: api)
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
        nextRecordsCursor = nil
        recordsGeneration += 1
        deletedRecordIDs = []
        recordIDsCreatedSinceRefresh = []
        recordsEditedSinceRefresh = [:]
        filteredRecords.select(game: nil)
        loadMoreRecordsError = nil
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

    /// Reload the newest page and restart paging from it.
    func refreshRecords() async {
        guard session != nil else { return }
        let generation = sessionGeneration
        isHydratingRecords = true
        defer { if generation == sessionGeneration { isHydratingRecords = false } }
        recordIDsCreatedSinceRefresh = []
        recordsEditedSinceRefresh = [:]
        do {
            let page = try await api.listRecordsPage(limit: Self.initialRecordsPageSize)
            guard generation == sessionGeneration else { return }
            let createdMeanwhile = records.filter { recordIDsCreatedSinceRefresh.contains($0.id) }
            records = createdMeanwhile
            appendRecords(from: page)
            recordsGeneration += 1
            recordsLastLoadedAt = Date()
            loadMoreRecordsError = nil
            saveSnapshot()
        } catch let apiError as APIError {
            guard generation == sessionGeneration else { return }
            errorMessage = apiError.errorDescription
            // Without a cursor, loading more means refreshing (see loadMoreRecords).
            if nextRecordsCursor == nil, !allRecordsLoaded { loadMoreRecordsError = errorMessage }
        } catch {
            guard generation == sessionGeneration else { return }
            errorMessage = error.localizedDescription
            if nextRecordsCursor == nil, !allRecordsLoaded { loadMoreRecordsError = errorMessage }
        }
    }

    /// Append the next page of older records. Triggered by the bottom-of-list
    /// sentinel in RecordsListView. No-op if we've already loaded everything
    /// or another page fetch is in flight.
    func loadMoreRecords() async {
        guard !isLoadingMoreRecords, !allRecordsLoaded, session != nil else { return }
        let generation = sessionGeneration
        isLoadingMoreRecords = true
        loadMoreRecordsError = nil
        defer { if generation == sessionGeneration { isLoadingMoreRecords = false } }
        guard let cursor = nextRecordsCursor else {
            // Only snapshot records so far, so there is no position to continue from.
            await refreshRecords()
            return
        }
        let pageGeneration = recordsGeneration
        do {
            let page = try await api.listRecordsPage(cursor: cursor, limit: Self.recordsPageSize)
            guard generation == sessionGeneration, pageGeneration == recordsGeneration else { return }
            appendRecords(from: page)
        } catch let apiError as APIError {
            guard generation == sessionGeneration, pageGeneration == recordsGeneration else { return }
            loadMoreRecordsError = apiError.errorDescription
        } catch {
            guard generation == sessionGeneration, pageGeneration == recordsGeneration else { return }
            loadMoreRecordsError = error.localizedDescription
        }
    }

    /// Append a page and advance the cursor, skipping records we already hold
    /// (the local copy may carry a newer edit) and ones deleted meanwhile.
    private func appendRecords(from page: RecordsPage) {
        let known = deletedRecordIDs.union(records.map(\.id))
        let new = page.records.filter { !known.contains($0.id) }
        records.append(contentsOf: new.map { recordsEditedSinceRefresh[$0.id] ?? $0 })
        nextRecordsCursor = page.nextCursor
        allRecordsLoaded = page.nextCursor == nil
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
        recordIDsCreatedSinceRefresh.insert(record.id)
        // A refresh may have fetched it before the create call returned.
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        filteredRecords.prepend(record)
    }

    func replaceRecord(_ record: GameRecord) {
        filteredRecords.replace(record)
        recordsEditedSinceRefresh[record.id] = record
        if let idx = records.firstIndex(where: { $0.id == record.id }) {
            records[idx] = record
        } else if !filteredRecords.contains(recordID: record.id) {
            // (One that only the filtered list holds is older than what's loaded
            // here, and arrives in its place when paging reaches it.)
            // Edge case: editing a record we don't currently have locally.
            // Prepend so the user sees their change immediately.
            records.insert(record, at: 0)
        }
    }

    func remove(recordID: UUID) {
        deletedRecordIDs.insert(recordID)
        records.removeAll { $0.id == recordID }
        filteredRecords.remove(recordID: recordID)
    }

    /// API call + local prune in one place so the views don't have to
    /// coordinate. Returns nil on success, or the message to show the user.
    /// Kept out of `errorMessage`, which the views read as "loading failed".
    func deleteRecord(id: UUID) async -> String? {
        let generation = sessionGeneration
        let outcome = await DeleteOutcome.attempt { try await api.deleteRecord(id: id) }
        if outcome == .removed, generation == sessionGeneration {
            remove(recordID: id)
            saveSnapshot()
        }
        return outcome.failureMessage
    }

    /// Same contract as `deleteRecord(id:)`.
    func deletePlayer(id: UUID) async -> String? {
        let generation = sessionGeneration
        let outcome = await DeleteOutcome.attempt { try await api.deleteSavedPlayer(id: id) }
        if outcome == .removed, generation == sessionGeneration {
            remove(playerID: id)
            saveSnapshot()
        }
        return outcome.failureMessage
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
