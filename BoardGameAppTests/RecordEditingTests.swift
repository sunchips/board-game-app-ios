import Foundation
import Testing
@testable import BoardGameApp

@Suite("Record detail — latest version")
@MainActor
struct RecordDetailLatestVersionTests {

    @Test("An edited record replaces the one the screen was pushed with")
    func editIsVisible() {
        let store = UserDataStore()
        let pushed = makeRecord(notes: "before")
        let edited = makeRecord(id: pushed.id, notes: "after")
        store.records = [makeRecord(notes: "other"), pushed]

        store.replaceRecord(edited)

        #expect(store.latestVersion(of: pushed) == edited)
    }

    @Test("A deleted record falls back to the last known version")
    func deleteFallsBack() {
        let store = UserDataStore()
        let record = makeRecord(notes: "kept")
        store.records = [makeRecord(notes: "other"), record]

        store.remove(recordID: record.id)

        #expect(store.latestVersion(of: record) == record)
    }
}

@Suite("Edit drafts")
@MainActor
struct EditDraftTests {

    @Test("An abandoned edit leaves nothing behind for the next one")
    func abandonedEditIsNotReused() {
        let game = GameCatalog.catan
        let record = makeRecord(notes: "saved")

        let abandoned = CreateRecordViewModel(game: game, editing: record)
        abandoned.notes = "never saved"
        abandoned.addPlayer()

        let next = CreateRecordViewModel(game: game, editing: record)
        #expect(next.notes == "saved")
        #expect(next.players.map(\.name) == ["Player A"])
    }

    @Test("Discarding a new-session draft yields a blank one on the next read")
    func discardedDraftIsBlank() {
        let store = DraftStore()
        let draft = store.draft(for: GameCatalog.catan)
        draft.addPlayer()

        store.discard(slug: GameCatalog.catan.slug)

        #expect(!store.hasDraft(slug: GameCatalog.catan.slug))
        #expect(store.draft(for: GameCatalog.catan).isPristine)
        // A model captured before the discard keeps its data; the save path
        // relies on that to work out achievements.
        #expect(draft.players.count == 1)
    }
}

private func makeRecord(id: UUID = UUID(), notes: String) -> GameRecord {
    GameRecord(
        id: id,
        game: "catan",
        yearPublished: 1995,
        variants: [],
        date: "2026-04-19",
        playerCount: 1,
        winners: [0],
        notes: notes,
        players: [
            RecordPlayer(
                name: "Player A",
                email: nil,
                identity: nil,
                team: nil,
                eliminated: nil,
                endState: ["victory_points": .integer(10)],
                savedPlayerID: nil,
            ),
        ],
        createdAt: Date(timeIntervalSince1970: 0),
    )
}
