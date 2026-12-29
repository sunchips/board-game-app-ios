import AuthenticationServices
import Foundation
import Testing
@testable import BoardGameApp

@Suite("Account deletion")
@MainActor
struct AccountDeletionTests {

    /// Records what the flow sends to the server.
    @MainActor
    private final class FakeServer {
        var received: [String?] = []
        var error: (any Error)?

        func delete(_ code: String?) throws {
            received.append(code)
            if let error { throw error }
        }
    }

    private struct AppleUnavailable: Error {}

    @Test("Apple's code is passed on to the server")
    func sendsCode() async {
        let server = FakeServer()
        let flow = AccountDeletionFlow(
            requestCode: { "code" },
            deleteAccount: { try server.delete($0) },
        )
        #expect(await flow.run())
        #expect(server.received == ["code"])
        #expect(!flow.isDeleting)
        #expect(flow.errorMessage == nil)
    }

    @Test("Deletion goes ahead without a code when Apple is unavailable")
    func appleUnavailable() async {
        let server = FakeServer()
        let flow = AccountDeletionFlow(
            requestCode: { throw AppleUnavailable() },
            deleteAccount: { try server.delete($0) },
        )
        #expect(await flow.run())
        #expect(server.received == [nil])
    }

    @Test("Cancelling Apple's sheet deletes nothing until the user chooses to skip Apple")
    func appleCancelled() async {
        let server = FakeServer()
        let flow = AccountDeletionFlow(
            requestCode: { throw ASAuthorizationError(.canceled) },
            deleteAccount: { try server.delete($0) },
        )
        #expect(await flow.run() == false)
        #expect(flow.offersSkippingApple)
        #expect(server.received.isEmpty)

        #expect(await flow.run(askingApple: false))
        #expect(server.received == [nil])
    }

    @Test("A server failure is shown and can be retried")
    func serverFailure() async {
        let server = FakeServer()
        server.error = APIError(status: 500, error: "Server", message: "Try later", violations: [])
        let flow = AccountDeletionFlow(
            requestCode: { "code" },
            deleteAccount: { try server.delete($0) },
        )
        #expect(await flow.run() == false)
        #expect(flow.errorMessage == "Try later")
        #expect(!flow.isDeleting)

        server.error = nil
        #expect(await flow.run())
        #expect(flow.errorMessage == nil)
    }
}
