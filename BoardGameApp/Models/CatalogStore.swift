import Foundation
import Observation
import os

/// The games the app offers right now: the bundled ones merged with the last
/// list the server sent, which is kept on disk for offline launches.
///
/// `GameCatalog.all` reads this from any thread, so the state sits behind a lock.
/// That rules out `@Observable`; the registrar is called by hand instead, and
/// views that read the catalog still update when a refresh changes it.
final class CatalogStore: Observable, Sendable {
    typealias Fetch = @Sendable () async throws -> Data

    static let shared = CatalogStore()

    private struct State: Sendable {
        var games: [GameDefinition]
        var refreshedAt: Date?
        var isRefreshing = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let registrar = ObservationRegistrar()
    private let bundled: [GameDefinition]
    private let cacheURL: URL?
    private let fetch: Fetch

    init(
        bundled: [GameDefinition] = GameCatalog.bundled,
        cacheURL: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appending(path: "game-catalog.json"),
        fetch: @escaping Fetch = { try await APIClient.shared.gameCatalogData() },
    ) {
        self.bundled = bundled
        self.cacheURL = cacheURL
        self.fetch = fetch
        var games = bundled
        if let cacheURL, let data = try? Data(contentsOf: cacheURL), let cached = RemoteGame.list(from: data) {
            games = GameCatalog.merge(bundled: bundled, remote: cached)
        }
        state = OSAllocatedUnfairLock(initialState: State(games: games))
    }

    /// Sorted by display name.
    var games: [GameDefinition] {
        registrar.access(self, keyPath: \.games)
        return state.withLock { $0.games }
    }

    /// Ask the server for the current list, unless the last answer is younger
    /// than `age` seconds. On any failure the present list simply stays.
    func refresh(ifOlderThan age: TimeInterval = 0) async {
        let shouldStart = state.withLock { state -> Bool in
            if state.isRefreshing { return false }
            if let last = state.refreshedAt, Date.now.timeIntervalSince(last) < age { return false }
            state.isRefreshing = true
            return true
        }
        guard shouldStart else { return }
        defer { state.withLock { $0.isRefreshing = false } }

        guard let data = try? await fetch(), let remote = RemoteGame.list(from: data) else { return }
        state.withLock { $0.refreshedAt = Date.now }
        // The response as it came, so a later app version can read more from it.
        if let cacheURL { try? data.write(to: cacheURL, options: .atomic) }
        let merged = GameCatalog.merge(bundled: bundled, remote: remote)
        await publish(merged)
    }

    /// On the main actor, since this is what makes views update.
    @MainActor
    private func publish(_ games: [GameDefinition]) {
        guard state.withLock({ $0.games }) != games else { return }
        registrar.withMutation(of: self, keyPath: \.games) {
            state.withLock { $0.games = games }
        }
    }
}
