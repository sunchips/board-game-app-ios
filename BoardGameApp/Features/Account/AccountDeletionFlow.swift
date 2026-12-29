import AuthenticationServices
import Foundation
import Observation

/// Drives account deletion once the user has confirmed it: ask Apple for a
/// code, then ask the server to delete. Without a code the server still deletes
/// the account, it just can't revoke the Apple sign-in, so Apple being
/// unavailable never blocks. Cancelling Apple's sheet does stop, because it may
/// mean "I changed my mind"; the user can then choose to go on without Apple.
@MainActor
@Observable
final class AccountDeletionFlow {
    private(set) var isDeleting = false
    var offersSkippingApple = false
    var errorMessage: String?

    private let requestCode: @MainActor () async throws -> String?
    private let deleteAccount: @MainActor (String?) async throws -> Void

    init(
        requestCode: @escaping @MainActor () async throws -> String? = {
            try await AppleAuthorizationCodeRequester().requestCode()
        },
        deleteAccount: @escaping @MainActor (String?) async throws -> Void = { code in
            try await APIClient.shared.deleteAccount(authorizationCode: code)
        },
    ) {
        self.requestCode = requestCode
        self.deleteAccount = deleteAccount
    }

    /// Returns true once the server has confirmed the account is gone.
    func run(askingApple: Bool = true) async -> Bool {
        guard !isDeleting else { return false }
        isDeleting = true
        errorMessage = nil
        defer { isDeleting = false }

        var code: String?
        if askingApple {
            do {
                code = try await requestCode()
            } catch let error as ASAuthorizationError where error.code == .canceled {
                offersSkippingApple = true
                return false
            } catch {
                code = nil
            }
        }

        do {
            try await deleteAccount(code)
            return true
        } catch let apiError as APIError {
            errorMessage = apiError.errorDescription ?? "Couldn't delete your account"
        } catch {
            errorMessage = error.localizedDescription
        }
        return false
    }
}
