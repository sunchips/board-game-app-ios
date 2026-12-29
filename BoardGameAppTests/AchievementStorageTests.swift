import Foundation
import Testing
@testable import BoardGameApp

@Suite("Achievements — stored end state")
@MainActor
struct AchievementStorageTests {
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

    @Test("All nine achievements are stored, earned or not")
    func storesAllAchievements() {
        let model = CreateRecordViewModel(game: canvas)
        fill(model, score: 41)
        let endState = model.buildDraft().players[0].endState

        #expect(canvas.achievements.count == 9)
        for achievement in canvas.achievements {
            #expect(endState[achievement.slug] == .boolean(achievement.slug == "ach_40_points"))
        }
    }

    @Test("Editing recomputes detected achievements but keeps the self-reported one")
    func editRecomputes() {
        let existing = record(endState: [
            "score": .integer(48),
            "ach_40_points": .boolean(true),
            "ach_47_points": .boolean(true),
            "ach_max_all_cards": .boolean(true),
        ])
        let model = CreateRecordViewModel(game: canvas, editing: existing)
        model.players[0].integers["score"] = 40
        let endState = model.buildDraft().players[0].endState

        #expect(endState["ach_40_points"] == .boolean(true))
        #expect(endState["ach_47_points"] == .boolean(false))
        #expect(endState["ach_max_all_cards"] == .boolean(true))
    }

    @Test("Achievement keys have friendly names")
    func friendlyNames() {
        #expect(canvas.achievementName(for: "ach_7_silver") == "Rogue Artist")
        #expect(canvas.achievementName(for: "score") == nil)
    }

    @Test("Games without achievements gain no extra end-state keys")
    func noAchievements() {
        let catan = GameCatalog.catan
        let model = CreateRecordViewModel(game: catan)
        model.addPlayer()
        let keys = Set(model.buildDraft().players[0].endState.keys)
        #expect(keys == Set(catan.endStateFields.map(\.key)))
    }
}
