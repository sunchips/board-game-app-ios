import Foundation
import Testing
@testable import BoardGameApp

@Suite("Drafts on disk")
@MainActor
struct SavedDraftTests {
    private let files = UserFiles(
        folder: "Drafts",
        in: FileManager.default.temporaryDirectory.appending(path: "drafts-\(UUID().uuidString)"),
    )
    private let user = UUID()

    /// A store as it would be right after launch.
    private func openStore(for user: UUID, submittedIDs: Set<UUID> = []) -> DraftStore {
        let store = DraftStore(files: files)
        store.open(for: user, submittedIDs: submittedIDs)
        return store
    }

    @discardableResult
    private func saveDraft(of game: GameDefinition = GameCatalog.catan) -> CreateRecordViewModel {
        let store = openStore(for: user)
        let model = store.draft(for: game)
        fill(model)
        store.save(model)
        return model
    }

    private func fill(_ model: CreateRecordViewModel) {
        model.notes = "close one"
        model.day = CalendarDay(iso: "2026-04-19")!
        model.addPlayer()
        model.addPlayer()
        model.players[0].name = "Ann"
        model.players[1].name = "Bo"
        model.winnerIndexes = [1]
    }

    @Test("A draft comes back after a relaunch")
    func roundTrip() {
        let original = saveDraft()

        let store = openStore(for: user)
        #expect(store.hasDraft(slug: "catan"))
        let restored = store.draft(for: GameCatalog.catan)
        #expect(restored !== original)
        #expect(restored.savedDraft == original.savedDraft)
        #expect(restored.buildDraft() == original.buildDraft())
    }

    @Test("Every game's blank form round-trips", arguments: GameCatalog.all)
    func roundTripsEveryGame(game: GameDefinition) {
        let model = CreateRecordViewModel(game: game)
        model.addPlayer()
        #expect(CreateRecordViewModel(game: game, restoring: model.savedDraft).savedDraft == model.savedDraft)
    }

    @Test("The painting composer's card picks are kept")
    func keepsComposerPicks() {
        let model = CreateRecordViewModel(game: GameCatalog.canvas)
        model.addPlayer()
        model.players[0].integers["composer_1_red_e1"] = 2
        let restored = CreateRecordViewModel(game: GameCatalog.canvas, restoring: model.savedDraft)
        #expect(restored.players[0].integers["composer_1_red_e1"] == 2)
    }

    @Test("A changed game definition keeps what still fits")
    func changedDefinition() {
        func game(identities: [String], variants: [String], fields: [EndStateField]) -> GameDefinition {
            GameDefinition(
                slug: "test", displayName: "Test", yearPublished: nil, identityOptions: identities,
                supportsTeams: false, supportsElimination: false, variantOptions: variants,
                endStateFields: fields,
            )
        }
        let model = CreateRecordViewModel(game: game(
            identities: ["red", "blue"],
            variants: ["old", "kept"],
            fields: [
                .integer(key: "score", label: "Score"),
                .integer(key: "gone", label: "Gone"),
                .integer(key: "retyped", label: "Retyped"),
            ],
        ))
        fill(model)
        model.selectedVariants = ["old", "kept"]
        model.players[0].identity = "red"
        model.players[1].identity = "blue"
        model.players[0].integers = ["score": 50, "gone": 3, "retyped": 1]

        let restored = CreateRecordViewModel(
            game: game(
                identities: ["blue"],
                variants: ["kept"],
                fields: [
                    .integer(key: "score", label: "Score", max: 20),
                    .boolean(key: "retyped", label: "Retyped"),
                    .integer(key: "added", label: "Added", min: 2),
                ],
            ),
            restoring: model.savedDraft,
        )
        #expect(restored.players.map(\.identity) == ["", "blue"])
        #expect(restored.players[0].integers == ["score": 20, "added": 2])
        #expect(restored.players[0].booleans == ["retyped": false])
        #expect(restored.selectedVariants == ["kept"])
        #expect(restored.winnerIndexes == [1])
    }

    @Test("Damaged, incompatible and unknown drafts are dropped, the rest load")
    func dropsUnusableDrafts() throws {
        saveDraft()
        var future = CreateRecordViewModel(game: GameCatalog.calico).savedDraft
        future.version = SavedDraft.currentVersion + 1
        var unknown = CreateRecordViewModel(game: GameCatalog.calico).savedDraft
        unknown.game = "no-such-game"
        try files.write(Data("{\"version\":1,".utf8), name: "canvas.json", for: user)
        try files.write(JSONEncoder().encode(future), name: "calico.json", for: user)
        try files.write(JSONEncoder().encode(unknown), name: "no-such-game.json", for: user)

        let store = openStore(for: user)
        #expect(store.hasDraft(slug: "catan"))
        #expect(!store.hasDraft(slug: "canvas"))
        #expect(!store.hasDraft(slug: "calico"))
        #expect(Set(files.load(for: user).keys) == ["catan.json"])
    }

    @Test("A draft that reached the upload queue is not offered again")
    func dropsSubmittedDraft() {
        let model = saveDraft()
        #expect(!openStore(for: user, submittedIDs: [model.submissionID]).hasDraft(slug: "catan"))
    }

    @Test("Discarded drafts are gone from disk and can't be saved again")
    func discard() {
        let store = openStore(for: user)
        let model = store.draft(for: GameCatalog.catan)
        fill(model)
        store.save(model)
        store.discard(model)
        store.save(model)
        #expect(files.load(for: user).isEmpty)
    }

    @Test("Signing out deletes the drafts")
    func discardAll() {
        saveDraft()
        openStore(for: user).discardAll()
        #expect(files.load(for: user).isEmpty)
    }

    @Test("Another user neither sees the drafts nor leaves them on the device")
    func otherUser() {
        saveDraft()
        #expect(!openStore(for: UUID()).hasDraft(slug: "catan"))
        #expect(files.load(for: user).isEmpty)
    }
}
