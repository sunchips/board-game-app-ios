import Foundation
import Observation

/// Uploads new games, and keeps the ones that couldn't be uploaded on disk until
/// they are. Every new game goes through here: it is written to disk first, so
/// neither a lost connection nor the app being closed mid-upload loses it.
///
/// The queue belongs to one user. Ending the session only forgets it in memory;
/// the files wait for the same user to sign in again. Uploads carry the token of
/// the session they were queued under, never whichever one is current.
@MainActor
@Observable
final class PendingGamesStore {
    enum SubmitOutcome: Equatable, Sendable {
        case saved(GameRecord)
        /// Kept on this device, to be uploaded later.
        case queued
        case rejected(message: String)
    }

    /// Oldest first, which is also the upload order.
    private(set) var games: [PendingGame] = []
    /// The game being sent right now. It can't be edited or deleted meanwhile.
    private(set) var uploadingID: UUID?

    /// Open in the edit form, so not to be uploaded underneath it.
    @ObservationIgnored private var editingID: UUID?
    @ObservationIgnored private var session: AuthSession?
    /// Changes whenever the queue is replaced. An upload captures it before
    /// awaiting and leaves the store alone if it no longer matches.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    /// A sync was asked for while one was running, which may already have given up.
    @ObservationIgnored private var syncAgain = false
    /// Games that a `submit` call is waiting for, and their records once saved.
    @ObservationIgnored private var awaitedIDs: Set<UUID> = []
    @ObservationIgnored private var savedRecords: [UUID: GameRecord] = [:]

    private let api: APIClient
    private let files: UserFiles
    private let userData: UserDataStore?

    init(
        api: APIClient = .shared,
        files: UserFiles = UserFiles(folder: "PendingGames"),
        userData: UserDataStore? = nil,
    ) {
        self.api = api
        self.files = files
        self.userData = userData
    }

    // MARK: - Session

    /// Load this user's queue and start uploading it.
    @discardableResult
    func attach(session: AuthSession) -> Task<Void, Never> {
        detach()
        self.session = session
        games = files.load(for: session.user.id).values
            .compactMap { try? JSONDecoder().decode(PendingGame.self, from: $0) }
            .sorted { $0.sequence < $1.sequence }
        return Task { await sync() }
    }

    /// Forget the queue in memory. The files stay for this user's next sign-in.
    func detach() {
        generation += 1
        session = nil
        games = []
        uploadingID = nil
        editingID = nil
        syncTask = nil
        syncAgain = false
        awaitedIDs = []
        savedRecords = [:]
    }

    /// Permanently delete a user's queue, on disk and in memory. For account
    /// deletion; signing out must not call this.
    func purgeQueue(for userID: UUID) {
        if session?.user.id == userID { detach() }
        files.removeAll(for: userID)
    }

    // MARK: - Changing the queue

    /// Save a new game, or new contents for a pending one, and try to upload it.
    /// A refused new game is not kept: the form it came from still has it.
    func submit(id: UUID, draft: RecordDraft) async -> SubmitOutcome {
        let existing = games.first { $0.id == id }
        var game = existing ?? PendingGame(
            id: id,
            savedAt: Date(),
            sequence: (games.last?.sequence ?? 0) + 1,
            draft: draft,
        )
        game.draft = draft
        game.rejection = nil
        game.editedAfterAttempt = game.wasAttempted
        do {
            try store(game)
        } catch {
            return .rejected(message: "Couldn't save on this device: \(error.localizedDescription)")
        }
        if editingID == id { editingID = nil }

        let generation = self.generation
        awaitedIDs.insert(id)
        await sync()
        // The session ended meanwhile. The game is on disk for the next one.
        guard generation == self.generation else { return .queued }
        awaitedIDs.remove(id)

        if let record = savedRecords.removeValue(forKey: id) { return .saved(record) }
        guard let rejection = games.first(where: { $0.id == id })?.rejection else { return .queued }
        if existing == nil { remove(id) }
        return .rejected(message: rejection)
    }

    /// Holds the game back while it is open for editing. False when it's too
    /// late because it is being uploaded or already has been.
    func beginEditing(_ id: UUID) -> Bool {
        guard uploadingID != id, games.contains(where: { $0.id == id }) else { return false }
        editingID = id
        return true
    }

    /// Editing was abandoned, or is over. Uploading may go on.
    func endEditing() {
        guard editingID != nil else { return }
        editingID = nil
        Task { await sync() }
    }

    func delete(_ id: UUID) {
        guard uploadingID != id else { return }
        remove(id)
    }

    /// Upload a refused game again as it is, e.g. once the server knows the game.
    func retry(_ id: UUID) async {
        guard var game = games.first(where: { $0.id == id }) else { return }
        game.rejection = nil
        update(game)
        await sync()
    }

    private func store(_ game: PendingGame) throws {
        guard let session else {
            throw APIError(status: 401, error: "Unauthorized", message: "You're signed out", violations: [])
        }
        let data = try JSONEncoder().encode(game)
        try files.write(data, name: Self.fileName(game.id), for: session.user.id)
        replaceInMemory(game)
    }

    /// For bookkeeping changes: the game itself is on disk already, so a failed
    /// write is not worth stopping for.
    private func update(_ game: PendingGame) {
        do { try store(game) } catch { replaceInMemory(game) }
    }

    private func replaceInMemory(_ game: PendingGame) {
        if let index = games.firstIndex(where: { $0.id == game.id }) {
            games[index] = game
        } else {
            games.append(game)
        }
    }

    private func remove(_ id: UUID) {
        games.removeAll { $0.id == id }
        if let session { files.remove(name: Self.fileName(id), for: session.user.id) }
    }

    private static func fileName(_ id: UUID) -> String { "\(id.uuidString).json" }

    // MARK: - Uploading

    /// Upload what's waiting, one game at a time in order. Returns when done or
    /// when there's no point in going on; safe to call at any time.
    func sync() async {
        if syncTask != nil {
            syncAgain = true
        } else {
            let generation = self.generation
            syncTask = Task { await runSync(generation) }
        }
        await syncTask?.value
    }

    private func runSync(_ generation: Int) async {
        guard generation == self.generation else { return }
        var uploadedAny = false
        repeat {
            syncAgain = false
            if await uploadWaitingGames(generation) { uploadedAny = true }
            guard generation == self.generation else { return }
        } while syncAgain
        syncTask = nil
        // The server adds players it didn't know to the roster.
        if uploadedAny, let userData {
            Task { await userData.refreshPlayers() }
        }
    }

    /// One pass over the queue, trying each game at most once. True if any were saved.
    private func uploadWaitingGames(_ generation: Int) async -> Bool {
        var tried: Set<UUID> = []
        var uploadedAny = false
        while let session, !session.isExpired,
              var game = games.first(where: {
                  $0.rejection == nil && $0.id != editingID && !tried.contains($0.id)
              }) {
            tried.insert(game.id)
            if !game.wasAttempted {
                game.wasAttempted = true
                update(game)
            }
            uploadingID = game.id
            let result = await upload(game, token: session.token)
            guard generation == self.generation else { return uploadedAny }
            uploadingID = nil

            switch result {
            case .success(let record):
                remove(game.id)
                if awaitedIDs.contains(game.id) { savedRecords[game.id] = record }
                userData?.prependRecord(record)
                uploadedAny = true
            case .failure(.rejected(let message)):
                game.rejection = message
                update(game)
            case .failure(.tryThisLater):
                continue
            case .failure(.tryAllLater):
                return uploadedAny
            }
        }
        return uploadedAny
    }

    private enum UploadResult {
        case success(GameRecord)
        case failure(UploadFailure)
    }

    private func upload(_ game: PendingGame, token: String) async -> UploadResult {
        do {
            let created = try await api.createRecord(game.draft, idempotencyKey: game.id, sessionToken: token)
            guard game.editedAfterAttempt else { return .success(created) }
            return .success(try await api.updateRecord(id: created.id, body: game.draft, sessionToken: token))
        } catch {
            return .failure(UploadFailure(error))
        }
    }
}
