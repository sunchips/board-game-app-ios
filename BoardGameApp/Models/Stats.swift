import Foundation

/// Response of `GET /api/stats`. The server does all the counting; the rules
/// (ties, cooperative games, teammates) are documented on its `StatsCalculator`.
///
/// Decoded with `.convertFromSnakeCase`, so names must match what that strategy
/// produces: `savedPlayerId`, not `savedPlayerID`.
struct Stats: Decodable, Hashable, Sendable {
    let totalPlays: Int
    let games: [GameStats]
    let players: [PlayerStats]
    let headToHead: [HeadToHeadStats]

    /// Everyone `player` has faced, from that player's side, most games first.
    func matchups(for player: PlayerStats) -> [Matchup] {
        let playersByKey = Dictionary(players.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        return headToHead.compactMap { pair in
            if pair.playerA == player.key, let opponent = playersByKey[pair.playerB] {
                return Matchup(
                    opponent: opponent, games: pair.gamesTogether,
                    wins: pair.winsA, opponentWins: pair.winsB,
                )
            }
            if pair.playerB == player.key, let opponent = playersByKey[pair.playerA] {
                return Matchup(
                    opponent: opponent, games: pair.gamesTogether,
                    wins: pair.winsB, opponentWins: pair.winsA,
                )
            }
            return nil
        }
    }
}

struct GameStats: Decodable, Hashable, Sendable, Identifiable {
    var id: String { game }
    let game: String
    let plays: Int
    let lastPlayed: String        // ISO yyyy-MM-dd (server format)
}

struct PlayerStats: Decodable, Hashable, Sendable, Identifiable {
    var id: String { key }
    let key: String
    /// Nil for players known only by name, from records that predate the roster.
    let savedPlayerId: UUID?
    let name: String
    let isSelf: Bool
    let plays: Int
    let wins: Int
    /// From 0 to 1.
    let winRate: Double
}

struct HeadToHeadStats: Decodable, Hashable, Sendable {
    /// `PlayerStats.key` of each side.
    let playerA: String
    let playerB: String
    let gamesTogether: Int
    let winsA: Int
    let winsB: Int
}

/// One head-to-head pair seen from one player's side.
struct Matchup: Hashable, Sendable, Identifiable {
    var id: String { opponent.key }
    let opponent: PlayerStats
    let games: Int
    let wins: Int
    let opponentWins: Int
}
