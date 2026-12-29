import Foundation

/// A new game that the server hasn't confirmed yet.
struct PendingGame: Codable, Hashable, Sendable, Identifiable {
    /// Also sent as the `Idempotency-Key`, so uploading it again never creates
    /// a second record.
    let id: UUID
    let savedAt: Date
    /// Upload order.
    let sequence: Int
    var draft: RecordDraft
    /// An upload was started, so the server may hold this game already even
    /// though we never saw it say so.
    var wasAttempted = false
    /// Edited after such an upload. The server answers a repeated create with
    /// what it stored first, so the edit has to follow as an update.
    var editedAfterAttempt = false
    /// Why the server refused it. Not uploaded again until the user acts.
    var rejection: String?

    /// The game as a record, for the views that show one.
    var preview: GameRecord {
        GameRecord(
            id: id,
            game: draft.game,
            yearPublished: draft.yearPublished,
            variants: draft.variants,
            date: draft.date,
            playerCount: draft.playerCount,
            winners: draft.winners,
            notes: draft.notes,
            players: draft.players.map {
                RecordPlayer(
                    name: $0.name,
                    email: $0.email,
                    identity: $0.identity,
                    team: $0.team,
                    eliminated: $0.eliminated,
                    endState: $0.endState,
                    savedPlayerID: $0.savedPlayerID,
                )
            },
            createdAt: savedAt,
        )
    }
}
