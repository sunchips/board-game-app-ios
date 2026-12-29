import Foundation
import Testing
@testable import BoardGameApp

/// Shaped like the server's `GET /api/games`: snake_case, nulls left out.
private func body(_ games: String...) -> Data {
    Data("[\(games.joined(separator: ","))]".utf8)
}

private func merged(_ games: String..., onto bundled: [GameDefinition] = GameCatalog.bundled) throws -> [GameDefinition] {
    let remote = try #require(RemoteGame.list(from: Data("[\(games.joined(separator: ","))]".utf8)))
    return GameCatalog.merge(bundled: bundled, remote: remote)
}

private let azul = """
    {"slug": "azul", "display_name": "Azul", "year_published": 2017,
     "identity_options": [], "supports_teams": false, "supports_elimination": false, "is_cooperative": false,
     "variants": ["crystal-mosaic"], "achievements": [],
     "score_formula": {"wall_vp": 1, "floor_penalty": -1},
     "end_state_fields": [
       {"key": "wall_vp", "type": "integer", "min": 0, "label": "Wall VP"},
       {"key": "floor_penalty", "type": "integer", "min": 0, "max": 14, "label": "Floor Penalty", "group": "Penalties"},
       {"key": "net", "type": "integer", "label": "Net"},
       {"key": "ended_game", "type": "boolean", "label": "Ended the Game"}
     ]}
    """

@Suite("Remote catalog — decoding and merging")
struct RemoteCatalogTests {

    @Test("A game the app has never heard of becomes a full definition")
    func newGame() throws {
        let games = try merged(azul)
        #expect(games.count == GameCatalog.bundled.count + 1)
        #expect(games.map(\.displayName) == games.map(\.displayName).sorted())

        let game = try #require(games.first { $0.slug == "azul" })
        #expect(game == GameDefinition(
            slug: "azul", displayName: "Azul", yearPublished: 2017,
            identityOptions: [], supportsTeams: false, supportsElimination: false,
            variantOptions: ["crystal-mosaic"],
            scoreFormula: ["wall_vp": 1, "floor_penalty": -1],
            endStateFields: [
                .integer(key: "wall_vp", label: "Wall VP"),
                .integer(key: "floor_penalty", label: "Floor Penalty", max: 14, group: "Penalties"),
                // No minimum in the schema, so it may go below zero.
                .integer(key: "net", label: "Net", min: -999),
                .boolean(key: "ended_game", label: "Ended the Game"),
            ]))
    }

    @Test("A known game takes the server's values")
    func knownGame() throws {
        let games = try merged("""
            {"slug": "hibachi", "display_name": "Hibachi!", "year_published": 2021, "achievements": [],
             "identity_options": ["black", "blue", "green", "red", "yellow"], "variants": [],
             "end_state_fields": [{"key": "recipes_completed", "type": "integer", "min": 0, "max": 4, "label": "Recipes"}]}
            """)
        #expect(games.count == GameCatalog.bundled.count)
        let game = try #require(games.first { $0.slug == "hibachi" })
        #expect(game.displayName == "Hibachi!")
        #expect(game.identityOptions.last == "yellow")
        #expect(game.endStateFields == [.integer(key: "recipes_completed", label: "Recipes", max: 4)])
    }

    @Test("A server that predates the presentation fields doesn't strip Canvas")
    func olderServer() throws {
        let games = try merged("""
            {"slug": "canvas", "display_name": "Canvas", "identity_options": [],
             "supports_teams": false, "supports_elimination": false, "is_cooperative": false,
             "variants": ["composition", "consistency", "emphasis", "hierarchy", "movement"],
             "end_state_fields": [
               {"key": "score", "type": "integer", "min": 0},
               {"key": "painting_1_red", "type": "integer", "min": 0},
               {"key": "ach_40_points", "type": "boolean"},
               {"key": "ach_max_all_cards", "type": "boolean"}]}
            """)
        let canvas = try #require(games.first { $0.slug == "canvas" })
        #expect(canvas.requiredVariantCount == 4)
        #expect(canvas.yearPublished == 2021)
        #expect(canvas.achievements == GameCatalog.canvas.achievements)
        #expect(canvas.endStateFields == [
            .integer(key: "score", label: "Score"),
            .integer(key: "painting_1_red", label: "Red", group: "Painting 1"),
            .boolean(key: "ach_max_all_cards", label: "Max Ribbons from All 4 Cards", group: "Achievements"),
        ])
    }

    @Test("Achievement conditions decode to the bundled ones")
    func conditions() throws {
        let games = try merged("""
            {"slug": "canvas", "variants": [], "end_state_fields": [], "achievements": [
              {"slug": "ach_all_conditions", "name": "Jack of All Trades",
               "description": "Meet all 4 scoring conditions with 1 painting",
               "condition": {"type": "any_of", "conditions": [
                 {"type": "all_of", "conditions": [
                   {"type": "boolean_equals", "key": "painting_1_scored", "value": true},
                   {"type": "integer_at_most", "key": "painting_1_silver", "value": 0}]},
                 {"type": "all_of", "conditions": [
                   {"type": "boolean_equals", "key": "painting_2_scored", "value": true},
                   {"type": "integer_at_most", "key": "painting_2_silver", "value": 0}]},
                 {"type": "all_of", "conditions": [
                   {"type": "boolean_equals", "key": "painting_3_scored", "value": true},
                   {"type": "integer_at_most", "key": "painting_3_silver", "value": 0}]}]}},
              {"slug": "ach_14_ribbons", "name": "Ribbon Hunter", "description": "Score 14+ ribbons",
               "condition": {"type": "sum_at_least", "value": 14,
                 "keys": ["red_ribbons", "green_ribbons", "blue_ribbons", "purple_ribbons"]}},
              {"slug": "ach_40_points", "name": "Point Collector", "description": "Score 40+ points",
               "condition": {"type": "integer_at_least", "key": "score", "value": 40}}]}
            """)
        let canvas = try #require(games.first { $0.slug == "canvas" })
        let wanted = ["ach_all_conditions", "ach_14_ribbons", "ach_40_points"]
        #expect(canvas.achievements.map(\.slug) == wanted)
        for achievement in canvas.achievements {
            #expect(GameCatalog.canvas.achievements.contains(achievement), "\(achievement.slug) differs")
        }
    }

    @Test("Unknown members, types and conditions don't cost the game")
    func unknownContent() throws {
        let games = try merged("""
            {"slug": "future", "display_name": 7, "hologram": {"a": [1]}, "variants": ["a", "a"],
             "required_variant_count": 3, "identity_options": "none",
             "end_state_fields": [
               {"key": "gold_vp", "type": "integer", "min": 0, "sparkle": true},
               {"key": "gold_vp", "type": "integer", "min": 0},
               {"key": "mood", "type": "text", "label": "Mood"},
               {"type": "integer"},
               {"key": "ach_moon", "type": "boolean"},
               {"key": "ach_mix", "type": "boolean"}],
             "achievements": [
               {"slug": "ach_moon", "name": "Moon", "condition": {"type": "moon_phase"}},
               {"slug": "ach_mix", "name": "Mix", "condition": {"type": "any_of", "conditions": [
                 {"type": "integer_at_least", "key": "gold_vp", "value": 1}, {"type": "moon_phase"}]}},
               {"name": "No slug"}]}
            """)
        let game = try #require(games.first { $0.slug == "future" })
        #expect(game.displayName == "Future")
        #expect(game.variantOptions == ["a"])
        // Three out of one variant can't be chosen.
        #expect(game.requiredVariantCount == nil)
        #expect(game.identityOptions.isEmpty)
        #expect(game.endStateFields == [.integer(key: "gold_vp", label: "Gold VP")])
        #expect(game.achievements.map(\.slug) == ["ach_moon", "ach_mix"])
        #expect(game.achievements.allSatisfy { !$0.condition.isSupported })
        #expect(game.achievements.allSatisfy { !$0.isMet(integers: ["gold_vp": 5], booleans: [:]) })
        #expect(game.achievementName(for: "ach_moon") == "Moon")
    }

    @Test("Only the unreadable entries of a list are lost")
    func lossyList() throws {
        let games = try #require(RemoteGame.list(from: body("null", #"{"display_name": "No slug"}"#, "3", azul)))
        #expect(games.map(\.slug) == ["azul"])
        #expect(RemoteGame.list(from: body()) == nil)
        #expect(RemoteGame.list(from: Data("<html>".utf8)) == nil)
        #expect(RemoteGame.list(from: Data(#"{"error": "x"}"#.utf8)) == nil)
    }

    @Test("Of two games with one slug, the edition the app has wins")
    func sharedSlug() throws {
        let games = try merged(
            #"{"slug": "coup", "display_name": "Coup (1988)", "year_published": 1988, "end_state_fields": []}"#,
            #"{"slug": "coup", "display_name": "Coup (2012)", "year_published": 2012, "end_state_fields": []}"#)
        #expect(games.filter { $0.slug == "coup" }.map(\.yearPublished) == [2012])
    }
}

@Suite("Catalog store — cache and refresh")
struct CatalogStoreTests {
    private struct Offline: Error {}

    private let cache = FileManager.default.temporaryDirectory.appending(path: "catalog-\(UUID().uuidString).json")

    private func makeStore(_ fetch: @escaping CatalogStore.Fetch) -> CatalogStore {
        CatalogStore(bundled: [GameCatalog.catan], cacheURL: cache, fetch: fetch)
    }

    @Test("Starts with the bundled games and survives a failed refresh")
    func offline() async {
        let store = makeStore { throw Offline() }
        await store.refresh()
        #expect(store.games == [GameCatalog.catan])
        #expect(!FileManager.default.fileExists(atPath: cache.path))
    }

    @Test("A refresh adds games, and the next launch has them without a network")
    func cached() async {
        defer { try? FileManager.default.removeItem(at: cache) }
        let online = makeStore { body(azul) }
        await online.refresh()
        #expect(online.games.map(\.slug) == ["azul", "catan"])

        let relaunched = makeStore { throw Offline() }
        #expect(relaunched.games == online.games)
    }

    @Test("A broken answer or cache file changes nothing")
    func broken() async throws {
        defer { try? FileManager.default.removeItem(at: cache) }
        try Data("not json".utf8).write(to: cache)
        let store = makeStore { Data("[]".utf8) }
        #expect(store.games == [GameCatalog.catan])
        await store.refresh()
        #expect(store.games == [GameCatalog.catan])
        #expect(try Data(contentsOf: cache) == Data("not json".utf8))
    }

    @Test("A recent answer is not asked for again")
    func age() async {
        defer { try? FileManager.default.removeItem(at: cache) }
        let calls = Counter()
        let store = makeStore {
            await calls.increment()
            return body(azul)
        }
        await store.refresh(ifOlderThan: 3600)
        await store.refresh(ifOlderThan: 3600)
        #expect(await calls.value == 1)
        await store.refresh()
        #expect(await calls.value == 2)
    }
}

private actor Counter {
    private(set) var value = 0
    func increment() { value += 1 }
}

@Suite("Records and drafts when a definition changes")
@MainActor
struct DefinitionChangeTests {
    private func game(
        identities: [String] = [],
        variants: [String] = [],
        achievements: [GameAchievement] = [],
        fields: [EndStateField],
    ) -> GameDefinition {
        GameDefinition(
            slug: "duel", displayName: "Duel", yearPublished: nil,
            identityOptions: identities, supportsTeams: false, supportsElimination: false,
            variantOptions: variants, achievements: achievements, endStateFields: fields)
    }

    private func record(identity: String?, variants: [String], endState: [String: EndStateValue]) -> GameRecord {
        GameRecord(
            id: UUID(), game: "duel", yearPublished: nil, variants: variants, date: "2026-01-02",
            playerCount: 1, winners: [0], notes: nil,
            players: [
                RecordPlayer(
                    name: "Alex", email: nil, identity: identity, team: nil,
                    eliminated: nil, endState: endState, savedPlayerID: nil),
            ],
            createdAt: Date(timeIntervalSince1970: 0))
    }

    @Test("A draft moves to the new definition and keeps what was entered")
    func draftAdopts() throws {
        let old = game(
            identities: ["red", "blue"], variants: ["a", "b"],
            fields: [.integer(key: "vp", label: "VP"), .integer(key: "gone", label: "Gone")])
        let new = game(
            identities: ["blue"], variants: ["b"],
            fields: [.integer(key: "vp", label: "Points"), .integer(key: "workers", label: "Workers", min: 2)])
        let drafts = DraftStore()
        let draft = drafts.draft(for: old)
        draft.addPlayer()
        draft.addPlayer()
        draft.players[0].name = "Alex"
        draft.players[0].identity = "red"
        draft.players[0].integers["vp"] = 9
        draft.players[1].identity = "blue"
        draft.selectedVariants = ["a", "b"]
        draft.winnerIndexes = [0]

        #expect(drafts.draft(for: new) === draft)
        #expect(draft.game == new)
        let body = draft.buildDraft()
        #expect(body.variants == ["b"])
        #expect(body.winners == [0])
        #expect(body.players[0].name == "Alex")
        #expect(body.players.map(\.identity) == [nil, "blue"])
        #expect(body.players[0].endState == ["vp": .integer(9), "workers": .integer(2)])
    }

    @Test("Editing a record from before the change works")
    func editOldRecord() {
        let new = game(
            identities: ["blue"], variants: ["b"],
            fields: [.boolean(key: "crown", label: "Crown"), .integer(key: "vp", label: "VP")])
        let old = record(
            identity: "red", variants: ["a"],
            endState: ["crown": .integer(1), "vp": .integer(4), "gone": .integer(3)])
        let model = CreateRecordViewModel(game: new, editing: old)

        // What the record holds stays visible, so it can be replaced.
        #expect(new.identityChoices(including: model.players[0].identity) == ["blue", "red"])
        #expect(new.variantChoices(including: model.selectedVariants) == ["b", "a"])
        #expect(new.identityChoices(including: "") == ["blue"])
        #expect(model.buildDraft().players[0].endState == ["crown": .boolean(false), "vp": .integer(4)])
    }

    @Test("An achievement the app can't judge keeps its stored state")
    func unsupportedAchievement() {
        let moon = GameAchievement(slug: "ach_moon", name: "Moon", description: "", condition: .unsupported)
        let definition = game(achievements: [moon], fields: [.integer(key: "vp", label: "VP")])
        let stored = record(identity: nil, variants: [], endState: ["vp": .integer(1), "ach_moon": .boolean(true)])

        let edited = CreateRecordViewModel(game: definition, editing: stored).buildDraft()
        #expect(edited.players[0].endState["ach_moon"] == .boolean(true))

        let fresh = CreateRecordViewModel(game: definition)
        fresh.addPlayer()
        #expect(fresh.buildDraft().players[0].endState == ["vp": .integer(0)])
    }

    @Test("Bundled artwork is found; other games get the placeholder")
    func artwork() {
        #expect(GameImage.isBundled("catan"))
        #expect(!GameImage.isBundled("azul"))
    }
}
