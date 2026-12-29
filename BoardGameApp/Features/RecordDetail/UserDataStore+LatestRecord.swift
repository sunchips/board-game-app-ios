import Foundation

extension UserDataStore {
    /// The store's copy of `record`, or `record` itself when the store doesn't
    /// hold it (deleted, or not in the pages loaded so far).
    func latestVersion(of record: GameRecord) -> GameRecord {
        records.first { $0.id == record.id } ?? record
    }
}
