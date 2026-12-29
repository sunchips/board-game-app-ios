import AuthenticationServices
import Foundation
import Observation

/// Single source of truth for the signed-in session. Views observe this to
/// decide whether to show the login gate. `restore()` reads Keychain on
/// launch so returning users skip straight to the home screen.
///
/// Owns a reference to [UserDataStore] so it can prefetch the authenticated
/// bundle (players + records) the moment a session lands — either from a fresh
/// Apple sign-in or a Keychain restore — without the views having to coordinate.
@MainActor
@Observable
final class AuthStore {
    private(set) var session: AuthSession?
    private(set) var errorMessage: String?
    private(set) var isAuthenticating: Bool = false
    /// True for the duration of a first-sign-in account creation. Views can
    /// show a welcome/onboarding affordance on the next screen if they want.
    private(set) var wasNewUser: Bool = false
    /// True after the user deleted their account, until the next sign-in attempt. The
    /// login screen confirms the deletion with it.
    private(set) var didDeleteAccount: Bool = false

    let userData: UserDataStore
    let drafts: DraftStore
    let pendingGames: PendingGamesStore

    private let sessionKey: String
    // nonisolated(unsafe) so deinit (which is nonisolated) can read it. The
    // token is set once during init and read once during deinit — both on the
    // main actor in practice — so the unsafety is benign.
    nonisolated(unsafe) private var expiryObserver: NSObjectProtocol?

    init(
        userData: UserDataStore = UserDataStore(),
        drafts: DraftStore = DraftStore(),
        pendingGames: PendingGamesStore? = nil,
        sessionKey: String = "session",
    ) {
        self.userData = userData
        self.drafts = drafts
        self.pendingGames = pendingGames ?? PendingGamesStore(userData: userData)
        self.sessionKey = sessionKey
        restore()
        observeExpiryNotifications()
        if let session {
            Task { await userData.attach(session: session) }
            openUserFiles(for: session)
        } else {
            // Signed out or expired since last launch: nobody owns the cached
            // snapshots any more.
            userData.clear()
        }
    }

    deinit {
        if let expiryObserver { NotificationCenter.default.removeObserver(expiryObserver) }
    }

    private func observeExpiryNotifications() {
        expiryObserver = NotificationCenter.default.addObserver(
            forName: .apiSessionExpired,
            object: nil,
            queue: .main,
        ) { [weak self] _ in
            Task { @MainActor in self?.signOut() }
        }
    }

    var isSignedIn: Bool { session != nil && session?.isExpired == false }

    func restore() {
        #if DEBUG
        if let demo = DemoMode.session {
            session = demo
            return
        }
        #endif
        guard let raw = KeychainStore.read(sessionKey),
              let data = raw.data(using: .utf8),
              let decoded = try? Self.decoder.decode(AuthSession.self, from: data),
              !decoded.isExpired
        else {
            session = nil
            return
        }
        session = decoded
    }

    func handleAppleAuthorization(_ authorization: ASAuthorization) async {
        guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = credential.identityToken,
              let token = String(data: tokenData, encoding: .utf8)
        else {
            errorMessage = "Apple didn't return an identity token"
            return
        }
        let fullName = [credential.fullName?.givenName, credential.fullName?.familyName]
            .compactMap { $0 }
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        await exchangeToken(identityToken: token, fullName: fullName.isEmpty ? nil : fullName)
    }

    func signOut() {
        KeychainStore.delete(sessionKey)
        session = nil
        wasNewUser = false
        drafts.discardAll()
        pendingGames.detach()
        userData.clear()
    }

    private func openUserFiles(for session: AuthSession) {
        pendingGames.attach(session: session)
        drafts.open(for: session.user.id, submittedIDs: Set(pendingGames.games.map(\.id)))
    }

    /// Make `newSession` current. Drafts survive the same user signing back in
    /// over an expired session, but never carry over to someone else.
    func begin(_ newSession: AuthSession) {
        if session?.user.id != newSession.user.id { drafts.discardAll() }
        session = newSession
        openUserFiles(for: newSession)
    }

    private func exchangeToken(identityToken: String, fullName: String?) async {
        isAuthenticating = true
        errorMessage = nil
        didDeleteAccount = false
        defer { isAuthenticating = false }
        do {
            let response: AuthResponse = try await APIClient.shared.signInWithApple(
                AppleAuthRequest(identityToken: identityToken, fullName: fullName),
            )
            let newSession = AuthSession(
                token: response.token,
                expiresAt: response.expiresAt,
                user: response.user,
            )
            try persist(newSession)
            wasNewUser = response.isNewUser
            begin(newSession)
            await userData.attach(session: newSession)
        } catch let apiError as APIError {
            errorMessage = apiError.errorDescription ?? "Sign-in failed"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func persist(_ session: AuthSession) throws {
        let data = try Self.encoder.encode(session)
        guard let json = String(data: data, encoding: .utf8) else { return }
        try KeychainStore.save(json, for: sessionKey)
    }

    /// Call once the server has confirmed that `userID`'s account is gone.
    func finishAccountDeletion(of userID: UUID?) {
        signOut()
        if let userID { pendingGames.purgeQueue(for: userID) }
        URLCache.shared.removeAllCachedResponses()
        didDeleteAccount = true
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
