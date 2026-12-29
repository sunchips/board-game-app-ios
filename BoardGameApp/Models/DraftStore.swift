import Foundation
import Observation

/// Unfinished new-game forms, one per game. Once `open(for:)` has named the
/// signed-in user they are also kept on disk and survive the app being closed.
@MainActor
@Observable
final class DraftStore {
    private var drafts: [String: CreateRecordViewModel] = [:]
    @ObservationIgnored private var owner: UUID?
    private let files: UserFiles

    init(files: UserFiles = UserFiles(folder: "Drafts")) {
        self.files = files
    }

    /// Load `userID`'s drafts and delete everyone else's. Does nothing if they
    /// are open already. Drafts in `submittedIDs` were handed to the upload queue
    /// before the app closed, so they are finished. Unusable files are deleted.
    func open(for userID: UUID, submittedIDs: Set<UUID> = []) {
        guard owner != userID else { return }
        drafts.removeAll()
        owner = userID
        files.removeAll(except: userID)
        for (name, data) in files.load(for: userID) {
            guard let saved = SavedDraft.decode(data),
                  !submittedIDs.contains(saved.submissionID),
                  let game = GameCatalog.find(slug: saved.game)
            else {
                files.remove(name: name, for: userID)
                continue
            }
            drafts[game.slug] = CreateRecordViewModel(game: game, restoring: saved)
        }
    }

    func draft(for game: GameDefinition) -> CreateRecordViewModel {
        if let existing = drafts[game.slug] {
            existing.adopt(game)
            return existing
        }
        let vm = CreateRecordViewModel(game: game)
        drafts[game.slug] = vm
        return vm
    }

    /// Write `model` to disk. Ignores edits of existing games and drafts that
    /// have been discarded.
    func save(_ model: CreateRecordViewModel) {
        guard let owner, drafts[model.game.slug] === model else { return }
        let name = Self.fileName(model.game.slug)
        if model.isPristine {
            files.remove(name: name, for: owner)
        } else if let data = try? JSONEncoder().encode(model.savedDraft) {
            try? files.write(data, name: name, for: owner)
        }
    }

    func discard(slug: String) {
        drafts.removeValue(forKey: slug)
        if let owner { files.remove(name: Self.fileName(slug), for: owner) }
    }

    /// Discard `model`, but not a newer draft that has taken its place.
    func discard(_ model: CreateRecordViewModel) {
        guard drafts[model.game.slug] === model else { return }
        discard(slug: model.game.slug)
    }

    func discardAll() {
        drafts.removeAll()
        if let owner { files.removeAll(for: owner) }
        owner = nil
    }

    func hasDraft(slug: String) -> Bool {
        drafts[slug] != nil
    }

    private static func fileName(_ slug: String) -> String { "\(slug).json" }
}
