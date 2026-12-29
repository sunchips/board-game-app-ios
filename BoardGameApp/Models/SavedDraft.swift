import Foundation

/// On-disk form of an unfinished new-game form. Restoring goes through the
/// current game definition: fields the game no longer has are dropped, new ones
/// get their defaults, and values are brought into the current range.
struct SavedDraft: Codable, Equatable, Sendable {
    /// Raise when older app versions could misread the format, or this one
    /// theirs. Drafts with any other version are dropped.
    static let currentVersion = 1

    struct Player: Codable, Equatable, Sendable {
        var savedPlayerID: UUID?
        var name: String
        var email: String
        var identity: String
        var team: Int
        var eliminated: Bool
        var isSelf: Bool
        var integers: [String: Int]
        var booleans: [String: Bool]
    }

    var version = SavedDraft.currentVersion
    var submissionID: UUID
    var game: String
    var date: String
    var notes: String
    var players: [Player]
    var winners: [Int]
    var variants: [String]
    var teamIntegers: [String: Int]
    var teamBooleans: [String: Bool]

    /// Nil when `data` is damaged or from an incompatible app version.
    static func decode(_ data: Data) -> SavedDraft? {
        guard let draft = try? JSONDecoder().decode(SavedDraft.self, from: data),
              draft.version == currentVersion
        else { return nil }
        return draft
    }
}

extension CreateRecordViewModel {
    var savedDraft: SavedDraft {
        SavedDraft(
            submissionID: submissionID,
            game: game.slug,
            date: day.iso,
            notes: notes,
            players: players.map {
                SavedDraft.Player(
                    savedPlayerID: $0.savedPlayerID,
                    name: $0.name,
                    email: $0.email,
                    identity: $0.identity,
                    team: $0.team,
                    eliminated: $0.eliminated,
                    isSelf: $0.isSelf,
                    integers: $0.integers,
                    booleans: $0.booleans,
                )
            },
            winners: winnerIndexes.sorted(),
            variants: selectedVariants.sorted(),
            teamIntegers: teamIntegers,
            teamBooleans: teamBooleans,
        )
    }

    convenience init(game: GameDefinition, restoring saved: SavedDraft) {
        self.init(game: game)
        submissionID = saved.submissionID
        if let savedDay = CalendarDay(iso: saved.date) { day = savedDay }
        notes = saved.notes
        players = saved.players.map { player in
            var entry = PlayerEntry.blank(for: game)
            entry.savedPlayerID = player.savedPlayerID
            entry.name = player.name
            entry.email = player.email
            entry.identity = game.identityOptions.contains(player.identity) ? player.identity : ""
            entry.team = player.team
            entry.eliminated = player.eliminated
            entry.isSelf = player.isSelf
            entry.integers = game.currentIntegers(from: player.integers, defaults: entry.integers)
            entry.booleans = game.currentBooleans(from: player.booleans, defaults: entry.booleans)
            return entry
        }
        let validWinners = Set(saved.winners.filter { players.indices.contains($0) })
        // Cooperative games are won by everyone or no one.
        winnerIndexes = game.isCooperative && !validWinners.isEmpty ? Set(players.indices) : validWinners
        selectedVariants = Set(saved.variants).intersection(game.variantOptions)
        teamIntegers = game.currentIntegers(from: saved.teamIntegers, defaults: teamIntegers)
        teamBooleans = game.currentBooleans(from: saved.teamBooleans, defaults: teamBooleans)
    }
}

private extension GameDefinition {
    /// Card picks of the painting composer. App-only, so not among the fields.
    static let composerPrefix = "composer_"

    func currentIntegers(from saved: [String: Int], defaults: [String: Int]) -> [String: Int] {
        var result = defaults
        for (key, value) in saved where key.hasPrefix(Self.composerPrefix) { result[key] = value }
        for case .integer(let key, _, let min, let max, _) in endStateFields {
            if let value = saved[key] { result[key] = IntegerEntry(min: min, max: max).clamp(value) }
        }
        return result
    }

    func currentBooleans(from saved: [String: Bool], defaults: [String: Bool]) -> [String: Bool] {
        var result = defaults
        for (key, value) in saved where key.hasPrefix(Self.composerPrefix) { result[key] = value }
        for case .boolean(let key, _, _) in endStateFields {
            if let value = saved[key] { result[key] = value }
        }
        return result
    }
}
