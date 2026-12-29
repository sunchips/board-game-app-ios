import AuthenticationServices
import UIKit

/// Asks Apple for a fresh, single-use authorization code. The server needs one
/// to revoke the app's Sign in with Apple grant when an account is deleted;
/// codes expire after five minutes, so the one from sign-in is no use.
@MainActor
final class AppleAuthorizationCodeRequester: NSObject {
    private var continuation: CheckedContinuation<String?, any Error>?
    private var controller: ASAuthorizationController?

    /// Returns nil if Apple answered without a code. Throws
    /// `ASAuthorizationError.canceled` when the user backs out.
    func requestCode() async throws -> String? {
        let request = ASAuthorizationAppleIDProvider().createRequest()
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        self.controller = controller
        defer { self.controller = nil }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    private func finish(_ result: Result<String?, any Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }
}

extension AppleAuthorizationCodeRequester: ASAuthorizationControllerDelegate {
    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithAuthorization authorization: ASAuthorization,
    ) {
        let credential = authorization.credential as? ASAuthorizationAppleIDCredential
        let code = credential?.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        finish(.success(code))
    }

    func authorizationController(
        controller: ASAuthorizationController,
        didCompleteWithError error: any Error,
    ) {
        finish(.failure(error))
    }
}

extension AppleAuthorizationCodeRequester: ASAuthorizationControllerPresentationContextProviding {
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            if let window = scene.keyWindow { return window }
        }
        return scenes.first.map { UIWindow(windowScene: $0) } ?? UIWindow()
    }
}
