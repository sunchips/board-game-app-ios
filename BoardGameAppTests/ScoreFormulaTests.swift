import Testing
@testable import BoardGameApp

@Suite("Score formula")
struct ScoreFormulaTests {

    @Test("Only Catan and Calico derive a total")
    func gamesWithFormula() {
        let slugs = Set(GameCatalog.all.filter { $0.scoreFormula != nil }.map(\.slug))
        #expect(slugs == ["catan", "calico"])
    }

    @Test("Formula keys are end-state fields")
    func keysExist() {
        for game in GameCatalog.all {
            let fields = Set(game.endStateFields.map(\.key))
            let keys = Set((game.scoreFormula ?? [:]).keys)
            #expect(keys.isSubset(of: fields), "\(game.slug) formula has unknown keys")
        }
    }

    @Test("Catan total weighs cities and bonus cards, ignoring roads and knights")
    func catanTotal() {
        let total = GameCatalog.catan.total(
            integers: ["settlements": 2, "cities": 2, "roads": 6, "dev_card_vp": 1, "knights_played": 4],
            booleans: ["longest_road": false, "largest_army": true],
        )
        #expect(total == 9)
    }

    @Test("Calico total is a plain sum")
    func calicoTotal() {
        let total = GameCatalog.calico.total(
            integers: ["cats_vp": 19, "buttons_vp": 12, "design_goal_vp": 18],
            booleans: [:],
        )
        #expect(total == 49)
    }

    @Test("A game without a formula has no total")
    func noFormula() {
        #expect(GameCatalog.scythe.total(integers: ["coins": 60], booleans: [:]) == nil)
        #expect(GameCatalog.scythe.total(endState: ["coins": .integer(60)]) == nil)
    }

    @Test("Total follows edits to a player entry")
    func liveTotal() {
        let game = GameCatalog.catan
        var entry = PlayerEntry.blank(for: game)
        #expect(game.total(integers: entry.integers, booleans: entry.booleans) == 0)
        entry.integers["cities"] = 3
        entry.booleans["longest_road"] = true
        #expect(game.total(integers: entry.integers, booleans: entry.booleans) == 8)
    }

    @Test("Saved end state totals, with missing fields as 0")
    func savedTotal() {
        let state: [String: EndStateValue] = [
            "settlements": .integer(3), "cities": .integer(1), "longest_road": .boolean(true),
        ]
        #expect(GameCatalog.catan.total(endState: state) == 7)
    }

    @Test("No total when no scoring field was recorded")
    func nothingRecorded() {
        #expect(GameCatalog.catan.total(endState: [:]) == nil)
        #expect(GameCatalog.catan.total(endState: ["roads": .integer(5)]) == nil)
    }
}
