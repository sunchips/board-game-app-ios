import Foundation
import Observation

@MainActor
@Observable
final class StatsViewModel {
    typealias Loader = @Sendable (_ game: String?) async throws -> Stats

    /// Nil until the first load for the current filter succeeds.
    private(set) var stats: Stats?
    private(set) var errorMessage: String?
    private(set) var isLoading = false
    private(set) var selectedGame: String?
    /// Slugs offered by the filter: every game with a play, as of the last
    /// unfiltered load.
    private(set) var availableGames: [String] = []

    private let loader: Loader
    /// Identifies the newest load, so a slower earlier one can't overwrite it.
    private var latestLoad = 0

    init(loader: @escaping Loader = { try await APIClient.shared.getStats(game: $0) }) {
        self.loader = loader
    }

    /// Drops the numbers on screen, since they belong to the previous filter.
    /// The view reloads when `selectedGame` changes.
    func select(game: String?) {
        guard game != selectedGame else { return }
        selectedGame = game
        stats = nil
        errorMessage = nil
    }

    /// Keeps the current stats or error visible until the new result arrives.
    func load() async {
        latestLoad += 1
        let load = latestLoad
        let game = selectedGame
        isLoading = true
        defer { if load == latestLoad { isLoading = false } }
        do {
            let loaded = try await loader(game)
            guard load == latestLoad, game == selectedGame else { return }
            stats = loaded
            errorMessage = nil
            if game == nil { availableGames = loaded.games.map(\.game) }
        } catch {
            // A cancelled load (tab left, filter changed) isn't a failure to show.
            guard !Task.isCancelled, load == latestLoad, game == selectedGame else { return }
            errorMessage = (error as? APIError)?.errorDescription ?? error.localizedDescription
        }
    }
}
