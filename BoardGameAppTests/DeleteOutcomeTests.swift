import Foundation
import Testing
@testable import BoardGameApp

@Suite("Delete outcome")
@MainActor
struct DeleteOutcomeTests {

    private func apiError(_ status: Int, message: String) -> APIError {
        APIError(status: status, error: "Error", message: message, violations: [])
    }

    @Test("A successful request counts as removed")
    func success() async {
        let outcome = await DeleteOutcome.attempt {}
        #expect(outcome == .removed)
        #expect(outcome.failureMessage == nil)
    }

    @Test("A 404 means it was already gone")
    func notFoundIsRemoved() async {
        let error = apiError(404, message: "Not found")
        let outcome = await DeleteOutcome.attempt { throw error }
        #expect(outcome == .removed)
    }

    @Test("Other API errors keep the server's message", arguments: [-1, 401, 409, 500])
    func apiFailure(status: Int) async {
        let error = apiError(status, message: "Nope")
        let outcome = await DeleteOutcome.attempt { throw error }
        #expect(outcome == .failed(message: "Nope"))
        #expect(outcome.failureMessage == "Nope")
    }

    @Test("An empty server message still gives the alert some text")
    func emptyMessage() async {
        let error = apiError(502, message: "")
        let outcome = await DeleteOutcome.attempt { throw error }
        #expect(outcome.failureMessage?.isEmpty == false)
    }

    @Test("Non-API errors are failures too")
    func otherFailure() async {
        let outcome = await DeleteOutcome.attempt { throw URLError(.timedOut) }
        #expect(outcome.failureMessage != nil)
    }
}
