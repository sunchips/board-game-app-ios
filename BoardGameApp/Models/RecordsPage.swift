import Foundation

/// One page of records, newest first. `nextCursor` is opaque: hand it back to
/// `APIClient.listRecordsPage` for the following page. Nil means last page.
struct RecordsPage: Sendable {
    let records: [GameRecord]
    let nextCursor: String?
}
