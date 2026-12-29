import Foundation
import Testing
@testable import BoardGameApp

@Suite("Painting composer — stored totals and picks")
@MainActor
struct PaintingCompositionTests {
    private func saved() -> PaintingComposition {
        PaintingComposition(
            paintingNumber: 1,
            integers: ["painting_1_hue": 5, "painting_1_tone": 2, "painting_1_silver": 3, "painting_2_hue": 4],
            booleans: [:]
        )
    }

    @Test("Without picks the stored totals are shown and flagged")
    func showsStoredTotals() {
        let composition = saved()
        #expect(!composition.hasPicks)
        #expect(composition.showsSavedTotals)
        #expect(composition.storedCount(.hue) == 5)
        #expect(composition.storedSilver == 3)
    }

    @Test("Re-selecting the current value writes nothing")
    func unchangedPickIsNoOp() {
        var composition = saved()
        composition.setElement(nil, color: .red, slot: 1)
        composition.setSilver(false, color: .red, bonus: .hue)
        #expect(composition.integers == saved().integers)
        #expect(composition.booleans.isEmpty)
    }

    @Test("A new pick replaces this painting's totals only")
    func pickReplacesTotals() {
        var composition = saved()
        composition.setElement(.shape, color: .red, slot: 1)
        composition.setElement(.shape, color: .blue, slot: 2)
        composition.setSilver(true, color: .red, bonus: .shape)

        #expect(composition.hasPicks)
        #expect(!composition.showsSavedTotals)
        #expect(composition.element(.red, slot: 1) == .shape)
        #expect(composition.storedCount(.shape) == 2)
        #expect(composition.storedCount(.hue) == 0)
        #expect(composition.storedCount(.tone) == 0)
        #expect(composition.storedSilver == 2)
        #expect(composition.integers["painting_2_hue"] == 4)
    }

    @Test("A blank painting has no saved totals to warn about")
    func blankPainting() {
        let blank = PaintingComposition(paintingNumber: 1, integers: [:], booleans: [:])
        #expect(!blank.showsSavedTotals)
    }

    @Test("Composer keys never reach the wire draft")
    func composerKeysStayLocal() {
        let model = CreateRecordViewModel(game: GameCatalog.canvas)
        model.addPlayer()
        var composition = PaintingComposition(
            paintingNumber: 1,
            integers: model.players[0].integers,
            booleans: model.players[0].booleans
        )
        composition.setElement(.hue, color: .red, slot: 1)
        composition.setSilver(true, color: .red, bonus: .hue)
        model.players[0].integers = composition.integers
        model.players[0].booleans = composition.booleans

        let endState = model.buildDraft().players[0].endState
        #expect(!endState.keys.contains { $0.hasPrefix("composer_") })
        #expect(endState["painting_1_hue"] == .integer(1))
        #expect(endState["painting_1_silver"] == .integer(1))
    }
}
