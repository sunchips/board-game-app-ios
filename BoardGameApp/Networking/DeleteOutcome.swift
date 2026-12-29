import Foundation

/// Result of asking the server to delete something, reduced to what the UI
/// needs: drop the local copy, or tell the user why it's still there.
enum DeleteOutcome: Equatable, Sendable {
    case removed
    case failed(message: String)

    /// Runs the delete call. A 404 means the row was already gone, which is
    /// what the user asked for, so it counts as removed.
    @MainActor
    static func attempt(_ request: @MainActor () async throws -> Void) async -> DeleteOutcome {
        do {
            try await request()
            return .removed
        } catch let apiError as APIError where apiError.status == 404 {
            return .removed
        } catch {
            // APIError is a LocalizedError, so this is its errorDescription.
            let message = error.localizedDescription
            return .failed(message: message.isEmpty ? "Something went wrong. Try again." : message)
        }
    }

    /// Text for the failure alert, nil when the delete went through.
    var failureMessage: String? {
        if case .failed(let message) = self { return message }
        return nil
    }
}
