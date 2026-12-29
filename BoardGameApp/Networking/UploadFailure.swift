import Foundation

/// What a failed upload of a pending game means for the queue.
enum UploadFailure: Equatable, Sendable {
    /// The server refused this game. Trying again unchanged won't help.
    case rejected(message: String)
    /// No connection, no valid session, or the server is down or busy: nothing
    /// else would get through now either.
    case tryAllLater
    /// Only this game failed (a 500, or an answer we can't read). Keep it for
    /// later, but don't let it hold up the others.
    case tryThisLater

    init(_ error: any Error) {
        guard let error = error as? APIError else {
            self = .tryAllLater
            return
        }
        switch error.status {
        case APIError.transport.status, 401, 408, 425, 429, 502, 503, 504:
            self = .tryAllLater
        case 400..<500:
            self = .rejected(message: error.errorDescription ?? "The server didn't accept this game")
        default:
            self = .tryThisLater
        }
    }
}
