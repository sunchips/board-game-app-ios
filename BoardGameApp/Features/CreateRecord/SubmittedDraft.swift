import Foundation

/// Holds on to a draft after it has been saved, so `CreateRecordView` can keep
/// rendering it (behind the achievements sheet, or while popping) once the
/// `DraftStore` has let go of it.
@MainActor
struct SubmittedDraft {
    private(set) var model: CreateRecordViewModel?

    /// Pins `model`, discards its draft from `store`, and returns the
    /// achievements its players earned.
    mutating func finish(
        _ model: CreateRecordViewModel,
        in store: DraftStore
    ) -> [(playerName: String, achievement: GameAchievement)] {
        self.model = model
        if let editingID = model.editingID {
            store.discard(slug: "edit_\(editingID.uuidString)")
        } else {
            store.discard(slug: model.game.slug)
        }
        return AchievementsRevealView.check(game: model.game, players: model.players)
    }
}
