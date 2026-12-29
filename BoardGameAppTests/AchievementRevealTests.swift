import Foundation
import Testing
@testable import BoardGameApp

@Suite("Achievements — reveal after save")
@MainActor
struct AchievementRevealTests {
    private let canvas = GameCatalog.canvas

    private func fill(_ model: CreateRecordViewModel, score: Int) {
        model.addPlayer()
        model.players[0].name = "Alex"
        model.players[0].integers["score"] = score
    }

    private func record(endState: [String: EndStateValue]) -> GameRecord {
        GameRecord(
            id: UUID(),
            game: "canvas",
            yearPublished: 2021,
            variants: ["composition", "emphasis", "space", "style"],
            date: "2026-01-02",
            playerCount: 1,
            winners: [0],
            notes: nil,
            players: [
                RecordPlayer(
                    name: "Alex", email: nil, identity: nil, team: nil,
                    eliminated: nil, endState: endState, savedPlayerID: nil),
            ],
            createdAt: Date(timeIntervalSince1970: 0)
        )
    }

    @Test("Finishing a new draft reports its achievements and leaves no draft")
    func finishNewDraft() {
        let store = DraftStore()
        let model = store.draft(for: canvas)
        fill(model, score: 41)

        var submitted = SubmittedDraft()
        let earned = submitted.finish(model, in: store)

        #expect(earned.map { $0.achievement.slug } == ["ach_40_points"])
        #expect(earned.map { $0.playerName } == ["Alex"])
        #expect(submitted.model === model)
        #expect(!store.hasDraft(slug: "canvas"))
    }

    @Test("Finishing an edit discards only that edit's draft")
    func finishEdit() {
        let store = DraftStore()
        let newDraft = store.draft(for: canvas)
        let existing = record(endState: ["score": .integer(10)])
        let model = store.editingDraft(for: canvas, record: existing)
        model.players[0].integers["score"] = 47

        var submitted = SubmittedDraft()
        let earned = submitted.finish(model, in: store)

        #expect(earned.map { $0.achievement.slug } == ["ach_40_points", "ach_47_points"])
        #expect(!store.hasDraft(slug: "edit_\(existing.id.uuidString)"))
        #expect(store.draft(for: canvas) === newDraft)
    }
}
