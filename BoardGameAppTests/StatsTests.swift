import Foundation
import Testing
@testable import BoardGameApp

@Suite("Stats")
struct StatsTests {

    /// Same key strategy as `APIClient`, on the body the server sends.
    private func decodeSample() throws -> Stats {
        let json = """
        {
          "total_plays": 4,
          "games": [{"game": "catan", "plays": 4, "last_played": "2026-04-20"}],
          "players": [
            {"key": "1b4e28ba-2fa1-11d2-883f-0016d3cca427",
             "saved_player_id": "1b4e28ba-2fa1-11d2-883f-0016d3cca427",
             "name": "Alex", "is_self": true, "plays": 4, "wins": 3, "win_rate": 0.75},
            {"key": "name:bea", "name": "Bea", "is_self": false,
             "plays": 4, "wins": 1, "win_rate": 0.25},
            {"key": "name:cam", "name": "Cam", "is_self": false,
             "plays": 1, "wins": 0, "win_rate": 0}
          ],
          "head_to_head": [
            {"player_a": "1b4e28ba-2fa1-11d2-883f-0016d3cca427", "player_b": "name:bea",
             "games_together": 4, "wins_a": 3, "wins_b": 1}
          ]
        }
        """
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(Stats.self, from: Data(json.utf8))
    }

    @Test("Decodes the server's snake_case body")
    func decodes() throws {
        let stats = try decodeSample()
        #expect(stats.totalPlays == 4)
        #expect(stats.games == [GameStats(game: "catan", plays: 4, lastPlayed: "2026-04-20")])
        #expect(stats.players[0].savedPlayerId == UUID(uuidString: "1b4e28ba-2fa1-11d2-883f-0016d3cca427"))
        #expect(stats.players[0].isSelf)
        #expect(stats.players[0].winRate == 0.75)
        #expect(stats.players[1].savedPlayerId == nil)
        #expect(stats.headToHead.count == 1)
    }

    @Test("Matchups are seen from the chosen player's side")
    func matchups() throws {
        let stats = try decodeSample()
        let alex = stats.players[0]
        let bea = stats.players[1]
        #expect(stats.matchups(for: alex) == [Matchup(opponent: bea, games: 4, wins: 3, opponentWins: 1)])
        #expect(stats.matchups(for: bea) == [Matchup(opponent: alex, games: 4, wins: 1, opponentWins: 3)])
        #expect(stats.matchups(for: stats.players[2]).isEmpty)
    }

    @Test("Count labels are singular only for one")
    func countLabels() {
        #expect(countLabel(0, "win") == "0 wins")
        #expect(countLabel(1, "win") == "1 win")
        #expect(countLabel(2, "win") == "2 wins")
    }
}

@Suite("Stats view model")
@MainActor
struct StatsViewModelTests {

    nonisolated private static func stats(games: [String]) -> Stats {
        Stats(
            totalPlays: games.count,
            games: games.map { GameStats(game: $0, plays: 1, lastPlayed: "2026-04-20") },
            players: [],
            headToHead: [],
        )
    }

    nonisolated private static let failure = APIError(
        status: 500, error: "Server", message: "Server is down", violations: [],
    )

    @Test("Filtering reloads for that game and keeps the full list of games")
    func filtering() async {
        let model = StatsViewModel { game in
            Self.stats(games: game.map { [$0] } ?? ["catan", "hanabi"])
        }
        await model.load()
        #expect(model.stats?.totalPlays == 2)
        #expect(model.availableGames == ["catan", "hanabi"])

        model.select(game: "hanabi")
        #expect(model.stats == nil)
        await model.load()
        #expect(model.stats?.games.map(\.game) == ["hanabi"])
        #expect(model.availableGames == ["catan", "hanabi"])
        #expect(!model.isLoading)
    }

    @Test("A failed first load shows the server's message")
    func failure() async {
        let model = StatsViewModel { _ in throw Self.failure }
        await model.load()
        #expect(model.stats == nil)
        #expect(model.errorMessage == "Server is down")
        #expect(!model.isLoading)
    }

    @Test("A failed load for one game doesn't discard the other games' stats")
    func failureAfterFilter() async {
        let model = StatsViewModel { game in
            if game != nil { throw Self.failure }
            return Self.stats(games: ["catan"])
        }
        await model.load()
        model.select(game: "catan")
        await model.load()
        #expect(model.errorMessage == "Server is down")

        model.select(game: nil)
        #expect(model.errorMessage == nil)
        await model.load()
        #expect(model.stats?.totalPlays == 1)
    }

    @Test("A result that arrives after the filter changed is ignored")
    func staleResult() async {
        let (gate, release) = AsyncStream<Void>.makeStream()
        let model = StatsViewModel { game in
            if game == nil {
                for await _ in gate { break }
            }
            return Self.stats(games: game.map { [$0] } ?? ["catan", "hanabi"])
        }
        let slow = Task { await model.load() }
        while !model.isLoading { await Task.yield() }

        model.select(game: "hanabi")
        await model.load()
        release.yield()
        await slow.value
        #expect(model.stats?.games.map(\.game) == ["hanabi"])
        #expect(!model.isLoading)
    }
}
