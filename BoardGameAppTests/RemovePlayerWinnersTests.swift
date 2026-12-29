import Foundation
import Testing
@testable import BoardGameApp

@Suite("CreateRecordViewModel — winners follow players on removal")
@MainActor
struct RemovePlayerWinnersTests {

    private func makeModel(slug: String, names: [String]) throws -> CreateRecordViewModel {
        let game = try #require(GameCatalog.find(slug: slug))
        let model = CreateRecordViewModel(game: game)
        for (index, name) in names.enumerated() {
            model.addPlayer()
            model.players[index].name = name
        }
        return model
    }

    private func winnerNames(_ model: CreateRecordViewModel) -> [String] {
        model.winnerIndexes.sorted().map { model.players[$0].name }
    }

    @Test("Removing a player ahead of the winner keeps the same winner")
    func removingBeforeWinnerShifts() throws {
        let model = try makeModel(slug: "catan", names: ["A", "B", "C"])
        model.winnerIndexes = [1]

        model.removePlayer(at: IndexSet(integer: 0))

        #expect(model.players.map(\.name) == ["B", "C"])
        #expect(model.winnerIndexes == [0])
        #expect(model.buildDraft().winners == [0])
    }

    @Test("Removing a player behind the winner leaves the winner alone")
    func removingAfterWinnerKeepsIndex() throws {
        let model = try makeModel(slug: "catan", names: ["A", "B", "C"])
        model.winnerIndexes = [1]

        model.removePlayer(at: IndexSet(integer: 2))

        #expect(winnerNames(model) == ["B"])
    }

    @Test("Removing the only winner leaves no winner, so submit is blocked")
    func removingWinnerDropsIt() throws {
        let model = try makeModel(slug: "catan", names: ["A", "B", "C"])
        model.winnerIndexes = [1]
        #expect(model.canSubmit)

        model.removePlayer(at: IndexSet(integer: 1))

        #expect(model.winnerIndexes.isEmpty)
        #expect(!model.canSubmit)
    }

    @Test("Several offsets at once shift each winner by the removals ahead of it")
    func removingSeveralPlayers() throws {
        let model = try makeModel(slug: "catan", names: ["A", "B", "C", "D", "E"])
        model.winnerIndexes = [1, 2, 4]

        model.removePlayer(at: IndexSet([0, 2, 3]))

        #expect(model.players.map(\.name) == ["B", "E"])
        #expect(winnerNames(model) == ["B", "E"])
    }

    @Test("A won coop game stays won for everyone who remains")
    func coopWinSurvivesRemoval() throws {
        let model = try makeModel(slug: "hanabi", names: ["A", "B", "C", "D"])
        model.teamWon = true

        model.removePlayer(at: IndexSet(integer: 0))
        #expect(model.teamWon)
        #expect(model.winnerIndexes == [0, 1, 2])

        model.removePlayer(at: IndexSet([0, 2]))
        #expect(model.teamWon)
        #expect(model.winnerIndexes == [0])
    }

    @Test("A lost coop game stays lost after a removal")
    func coopLossSurvivesRemoval() throws {
        let model = try makeModel(slug: "hanabi", names: ["A", "B", "C"])
        model.teamWon = false

        model.removePlayer(at: IndexSet(integer: 1))

        #expect(!model.teamWon)
        #expect(model.winnerIndexes.isEmpty)
    }

    @Test("Removing every player clears the winners")
    func removingEveryoneClearsWinners() throws {
        for slug in ["catan", "hanabi"] {
            let model = try makeModel(slug: slug, names: ["A", "B"])
            model.winnerIndexes = [0, 1]

            model.removePlayer(at: IndexSet([0, 1]))

            #expect(model.players.isEmpty)
            #expect(model.winnerIndexes.isEmpty)
        }
    }
}
