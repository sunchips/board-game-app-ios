import Foundation

extension UserDataStore {
    /// The store's copy of `record`, or `record` itself when the store doesn't
    /// hold it (deleted, or not in the pages loaded so far).
    func latestVersion(of record: GameRecord) -> GameRecord {
        // The filtered list, when on, was fetched last and may be the only one
        // that reaches back far enough to hold this record.
        filteredRecords.records.first { $0.id == record.id }
            ?? records.first { $0.id == record.id }
            ?? record
    }
}
