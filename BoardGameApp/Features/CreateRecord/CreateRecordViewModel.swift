import Foundation
import Observation

@MainActor
@Observable
final class CreateRecordViewModel {
    private(set) var game: GameDefinition

    /// The day played. Kept as a plain day, not an instant, so it does not
    /// shift if the device changes time zone while the form is open.
    var day: CalendarDay
    private let timeZone: () -> TimeZone

    /// `day` as an instant in the user's time zone, for the DatePicker.
    var date: Date {
        get { day.noon(in: timeZone()) ?? .now }
        set { day = CalendarDay(containing: newValue, in: timeZone()) }
    }

    var notes: String = ""
    var players: [PlayerEntry]
    var winnerIndexes: Set<Int> = []
    var selectedVariants: Set<String> = []

    /// Cooperative games share an end state — everyone scores the same. These
    /// hold the shared values; at submit time they're stamped onto every
    /// player's draft. Initialised with the game's defaults (mins / false).
    var teamIntegers: [String: Int]
    var teamBooleans: [String: Bool]

    var isSubmitting: Bool = false
    var errorMessage: String?
    var didSubmit: GameRecord?

    /// If non-nil, submit() PUTs against this record's id instead of POSTing
    /// a new one. The view drives the create-vs-update distinction by passing
    /// `editing:` at init time.
    let editingID: UUID?

    /// Identifies a new game across upload attempts, so it is only created once.
    var submissionID = UUID()
    /// True when editing a game that is still waiting to be uploaded.
    private(set) var isEditingPendingGame = false
    /// Saved on this device, but not on the server yet.
    private(set) var isQueued = false

    /// Edit a game that hasn't been uploaded.
    convenience init(game: GameDefinition, pending: PendingGame) {
        self.init(game: game, editing: pending.preview)
        submissionID = pending.id
        isEditingPendingGame = true
        errorMessage = pending.rejection
    }

    /// `now` and `timeZone` are parameters so tests can inject them.
    init(
        game: GameDefinition,
        editing: GameRecord? = nil,
        now: Date = .now,
        timeZone: @escaping () -> TimeZone = { .autoupdatingCurrent },
    ) {
        self.game = game
        self.timeZone = timeZone
        self.day = editing.flatMap { CalendarDay(iso: $0.date) }
            ?? CalendarDay(containing: now, in: timeZone())
        self.editingID = editing?.id

        var ints: [String: Int] = [:]
        var bools: [String: Bool] = [:]
        for field in game.endStateFields {
            switch field {
            case .integer(let key, _, let min, let max, _): ints[key] = IntegerEntry(min: min, max: max).emptyValue
            case .boolean(let key, _, _): bools[key] = false
            }
        }
        self.teamIntegers = ints
        self.teamBooleans = bools

        if let editing {
            self.notes = editing.notes ?? ""
            self.players = editing.players.map { PlayerEntry.from(player: $0, game: game) }
            self.winnerIndexes = Set(editing.winners)
            self.selectedVariants = Set(editing.variants)
            // Cooperative: the per-player end_states are all identical (we
            // stamp from teamIntegers/teamBooleans at create time). Seed the
            // team fields from the first player so the Team Result section
            // reflects what's on disk.
            if game.isCooperative, let firstPlayer = editing.players.first {
                for field in game.endStateFields {
                    switch field {
                    case .integer(let key, _, _, _, _):
                        if case .integer(let v) = firstPlayer.endState[key] { self.teamIntegers[key] = v }
                    case .boolean(let key, _, _):
                        if case .boolean(let v) = firstPlayer.endState[key] { self.teamBooleans[key] = v }
                    }
                }
            }
        } else {
            self.players = []
        }
    }

    /// Move a draft to a newer definition of its game, keeping what was entered.
    /// Fields that are new start at their defaults; values the game no longer
    /// has are not sent.
    func adopt(_ newer: GameDefinition) {
        guard newer.slug == game.slug, newer != game else { return }
        game = newer
        let blank = PlayerEntry.blank(for: newer)
        teamIntegers.merge(blank.integers) { entered, _ in entered }
        teamBooleans.merge(blank.booleans) { entered, _ in entered }
        for index in players.indices {
            players[index].integers.merge(blank.integers) { entered, _ in entered }
            players[index].booleans.merge(blank.booleans) { entered, _ in entered }
            if !newer.identityOptions.contains(players[index].identity) { players[index].identity = "" }
        }
        selectedVariants.formIntersection(newer.variantOptions)
    }

    var isPristine: Bool {
        players.isEmpty &&
            notes.isEmpty &&
            winnerIndexes.isEmpty &&
            selectedVariants.isEmpty &&
            editingID == nil
    }

    var canSubmit: Bool {
        !isSubmitting &&
            players.count >= 1 &&
            players.allSatisfy { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty } &&
            (game.isCooperative || !winnerIndexes.isEmpty) &&
            winnerIndexes.allSatisfy { $0 < players.count } &&
            (game.requiredVariantCount == nil || selectedVariants.count == game.requiredVariantCount)
    }

    /// Coop-only convenience: mirror of `winnerIndexes` as a single Bool.
    /// `true` means every player index is a winner; `false` means the
    /// `winnerIndexes` set is empty. Reads/writes are valid only when
    /// `game.isCooperative` is true — the view gates on it.
    var teamWon: Bool {
        get { !winnerIndexes.isEmpty }
        set {
            winnerIndexes = newValue ? Set(players.indices) : []
        }
    }

    func addPlayer() {
        players.append(.blank(for: game))
        syncCooperativeWinners()
    }

    func addPlayers(from saved: [SavedPlayer]) {
        // Skip anyone already represented by their SavedPlayer.id — the picker
        // also filters these out, but this is the model-layer safety net so a
        // future call site can't accidentally double-add.
        let already = pickedSavedPlayerIDs
        let fresh = saved.filter { !already.contains($0.id) }
        players.append(contentsOf: fresh.map { PlayerEntry.from(saved: $0, game: game) })
        syncCooperativeWinners()
    }

    var hasSelf: Bool { players.contains(where: \.isSelf) }

    /// SavedPlayer ids currently represented in the draft. Used by the roster
    /// picker to disable rows that would otherwise be duplicate-adds.
    var pickedSavedPlayerIDs: Set<UUID> {
        Set(players.compactMap(\.linkedPlayerID))
    }

    /// Winners follow the player, not the position: a removed winner is
    /// dropped and every later winner shifts down by the number of players
    /// removed ahead of it. Cooperative games keep their team outcome.
    func removePlayer(at offsets: IndexSet) {
        let teamHadWon = game.isCooperative && teamWon
        let remainingWinners = winnerIndexes.compactMap { idx -> Int? in
            guard players.indices.contains(idx), !offsets.contains(idx) else { return nil }
            return idx - offsets.filter { $0 < idx }.count
        }
        players.remove(atOffsets: offsets)
        winnerIndexes = teamHadWon ? Set(players.indices) : Set(remainingWinners)
    }

    /// Maintain the all-or-nothing invariant for cooperative games as players
    /// are added: if any winner was marked, every player index is a
    /// winner; otherwise none are. No-op for competitive games.
    private func syncCooperativeWinners() {
        guard game.isCooperative else { return }
        if !winnerIndexes.isEmpty {
            winnerIndexes = Set(players.indices)
        }
    }

    /// Snapshot the current form into a wire-format draft. Pure / sync so it
    /// can be unit-tested without standing up an APIClient. `submit()` is the
    /// only production caller.
    func buildDraft() -> RecordDraft {
        let playerDrafts = players.map { entry -> PlayerDraft in
            guard game.isCooperative else { return entry.toDraft(game: game) }
            var copy = entry
            copy.integers = teamIntegers
            copy.booleans = teamBooleans
            return copy.toDraft(game: game)
        }
        return RecordDraft(
            game: game.slug,
            variants: selectedVariants.sorted(),
            yearPublished: game.yearPublished,
            date: day.iso,
            playerCount: players.count,
            winners: winnerIndexes.sorted(),
            notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes,
            players: playerDrafts,
        )
    }

    /// New games go through `pendingGames`, which keeps them if they can't be
    /// uploaded now. Edits of records on the server need a connection.
    func submit(to pendingGames: PendingGamesStore) async {
        guard canSubmit else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }

        let draft = buildDraft()
        guard let editingID, !isEditingPendingGame else {
            switch await pendingGames.submit(id: submissionID, draft: draft) {
            case .saved(let record): didSubmit = record
            case .queued: isQueued = true
            case .rejected(let message): errorMessage = message
            }
            return
        }

        do {
            didSubmit = try await APIClient.shared.updateRecord(id: editingID, body: draft)
        } catch let apiError as APIError {
            errorMessage = apiError.errorDescription ?? "Submission failed"
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct PlayerEntry: Identifiable, Hashable {
    let id = UUID()
    /// When this entry was populated from a row in the saved-player roster,
    /// this captures the SavedPlayer.id so duplicate-add affordances can
    /// recognise the player without resorting to fragile name matching.
    /// `nil` for manual entries.
    var savedPlayerID: UUID? = nil
    /// Name the record was stored with, set only on the edit path. See
    /// `linkedPlayerID`.
    var recordedName: String? = nil
    var name: String = ""
    var email: String = ""
    var identity: String = ""
    var team: Int = 1
    var eliminated: Bool = false
    var isSelf: Bool = false
    var integers: [String: Int]
    var booleans: [String: Bool]

    /// Roster row this entry currently stands for. Typing a different name over
    /// a stored player means a different person, so the link is dropped and the
    /// server resolves the new name; restoring the name restores the link.
    var linkedPlayerID: UUID? {
        guard let recordedName else { return savedPlayerID }
        let typed = name.trimmingCharacters(in: .whitespaces)
        let recorded = recordedName.trimmingCharacters(in: .whitespaces)
        return typed.caseInsensitiveCompare(recorded) == .orderedSame ? savedPlayerID : nil
    }

    static func blank(for game: GameDefinition) -> PlayerEntry {
        var integers: [String: Int] = [:]
        var booleans: [String: Bool] = [:]
        for field in game.endStateFields {
            switch field {
            case .integer(let key, _, let min, let max, _): integers[key] = IntegerEntry(min: min, max: max).emptyValue
            case .boolean(let key, _, _): booleans[key] = false
            }
        }
        return PlayerEntry(integers: integers, booleans: booleans)
    }

    static func from(saved: SavedPlayer, game: GameDefinition) -> PlayerEntry {
        var entry = PlayerEntry.blank(for: game)
        entry.savedPlayerID = saved.id
        entry.name = saved.name
        entry.email = saved.email ?? ""
        entry.isSelf = saved.isSelf
        return entry
    }

    /// Populate from a previously-saved RecordPlayer (the edit-record path).
    /// Pulls integers/booleans back out of the typed end_state map and rebinds
    /// savedPlayerID so the server skips its find-or-create on update.
    static func from(player: RecordPlayer, game: GameDefinition) -> PlayerEntry {
        var entry = PlayerEntry.blank(for: game)
        entry.savedPlayerID = player.savedPlayerID
        entry.recordedName = player.name
        entry.name = player.name
        entry.email = player.email ?? ""
        entry.identity = player.identity ?? ""
        entry.team = player.team ?? 1
        entry.eliminated = player.eliminated ?? false
        for (key, value) in player.endState {
            switch value {
            case .integer(let i): entry.integers[key] = i
            case .boolean(let b): entry.booleans[key] = b
            }
        }
        return entry
    }

    func toDraft(game: GameDefinition) -> PlayerDraft {
        var endState: [String: EndStateValue] = [:]
        for field in game.endStateFields {
            switch field {
            case .integer(let key, _, _, _, _):
                endState[key] = .integer(integers[key] ?? 0)
            case .boolean(let key, _, _):
                endState[key] = .boolean(booleans[key] ?? false)
            }
        }
        for (key, earned) in game.detectedAchievements(integers: integers, booleans: booleans) {
            endState[key] = .boolean(earned)
        }
        return PlayerDraft(
            name: name.trimmingCharacters(in: .whitespaces),
            email: email.trimmingCharacters(in: .whitespaces).isEmpty ? nil : email,
            identity: identity.isEmpty ? nil : identity,
            team: game.supportsTeams ? team : nil,
            eliminated: game.supportsElimination ? eliminated : nil,
            endState: endState,
            savedPlayerID: linkedPlayerID,
        )
    }
}
