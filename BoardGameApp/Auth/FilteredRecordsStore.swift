import Foundation
import Observation

/// Records of the one game the Records tab is filtered to, paged from the server
/// separately so that `UserDataStore.records` stays a contiguous newest-first
/// list. Owned by `UserDataStore`, which forwards local creates, edits and
/// deletes here and resets it whenever a session starts or ends.
@MainActor
@Observable
final class FilteredRecordsStore {
    /// Nil when no filter is on; everything below is then empty.
    private(set) var game: String?
    private(set) var records: [GameRecord] = []
    /// First page (initial load, refresh or retry) is on its way.
    private(set) var isLoading = false
    private(set) var isLoadingMore = false
    /// Why the latest load failed. Cleared when another one starts.
    private(set) var errorMessage: String?
    private var nextCursor: String?

    var hasMore: Bool { nextCursor != nil }

    private static let firstPageSize = 50
    private static let pageSize = 100

    /// Bumped by every first-page load and filter change. A response whose
    /// number is no longer current is discarded.
    @ObservationIgnored private var loadNumber = 0
    /// Local changes that a response already in flight may not know about.
    @ObservationIgnored private var createdIDs: Set<UUID> = []
    @ObservationIgnored private var editedRecords: [UUID: GameRecord] = [:]
    @ObservationIgnored private var deletedIDs: Set<UUID> = []

    private let api: APIClient

    init(api: APIClient) {
        self.api = api
    }

    /// Switch the filter; nil turns it off. `known` holds the game's records that
    /// are already on the device, shown until the server's first page replaces
    /// them. Returns the load it started, if any.
    @discardableResult
    func select(game newGame: String?, known: [GameRecord] = []) -> Task<Void, Never>? {
        guard newGame != game else { return nil }
        loadNumber += 1
        game = newGame
        records = newGame == nil ? [] : known
        isLoading = false
        isLoadingMore = false
        errorMessage = nil
        nextCursor = nil
        createdIDs = []
        editedRecords = [:]
        deletedIDs = []
        guard let newGame else { return nil }
        return startFirstPage(of: newGame)
    }

    /// Reload the newest page and restart paging from it.
    func refresh() async {
        guard let game else { return }
        await startFirstPage(of: game).value
    }

    /// Repeat whichever load failed.
    func retry() async {
        if hasMore { await loadMore() } else { await refresh() }
    }

    func loadMore() async {
        guard let game, let cursor = nextCursor, !isLoading, !isLoadingMore else { return }
        let load = loadNumber
        isLoadingMore = true
        errorMessage = nil
        do {
            let page = try await api.listRecordsPage(game: game, cursor: cursor, limit: Self.pageSize)
            guard load == loadNumber else { return }
            append(page)
        } catch {
            guard load == loadNumber else { return }
            errorMessage = Self.message(for: error)
        }
        isLoadingMore = false
    }

    /// The loading state is set before this returns, so an empty list never
    /// flashes "no records". The load runs in its own task because SwiftUI can
    /// cancel the one behind `.refreshable` when the list redraws.
    private func startFirstPage(of game: String) -> Task<Void, Never> {
        loadNumber += 1
        let load = loadNumber
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        nextCursor = nil
        createdIDs = []
        editedRecords = [:]
        return Task { await loadFirstPage(of: game, load: load) }
    }

    private func loadFirstPage(of game: String, load: Int) async {
        // Already superseded by another tap before this task got to run.
        guard load == loadNumber else { return }
        do {
            let page = try await api.listRecordsPage(game: game, limit: Self.firstPageSize)
            guard load == loadNumber else { return }
            records = records.filter { createdIDs.contains($0.id) }
            append(page)
        } catch {
            guard load == loadNumber else { return }
            errorMessage = Self.message(for: error)
        }
        isLoading = false
    }

    private func append(_ page: RecordsPage) {
        let skipped = deletedIDs.union(records.map(\.id))
        records += page.records
            .filter { !skipped.contains($0.id) }
            .map { editedRecords[$0.id] ?? $0 }
        nextCursor = page.nextCursor
    }

    private static func message(for error: any Error) -> String {
        (error as? APIError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: - Local changes, forwarded by UserDataStore

    func contains(recordID: UUID) -> Bool {
        records.contains { $0.id == recordID }
    }

    func prepend(_ record: GameRecord) {
        guard record.game == game else { return }
        createdIDs.insert(record.id)
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
    }

    func replace(_ record: GameRecord) {
        guard record.game == game else { return }
        editedRecords[record.id] = record
        if let index = records.firstIndex(where: { $0.id == record.id }) {
            records[index] = record
        }
    }

    func remove(recordID: UUID) {
        deletedIDs.insert(recordID)
        records.removeAll { $0.id == recordID }
    }
}

extension UserDataStore {
    /// Filter the Records tab to one game, or nil for all of them.
    @discardableResult
    func filterRecords(byGame slug: String?) -> Task<Void, Never>? {
        filteredRecords.select(game: slug, known: records.filter { $0.game == slug })
    }
}
