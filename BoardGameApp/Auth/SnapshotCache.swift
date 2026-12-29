import Foundation

/// Per-user snapshot files on disk. All access goes through one serial queue,
/// so removals wait for writes that were queued earlier: once `removeAll`
/// returns, no pending write can bring a removed file back.
struct SnapshotCache: Sendable {
    private static let prefix = "snapshot-"
    private static let suffix = ".json"

    private let directory: URL?
    private let queue = DispatchQueue(label: "boardgame.snapshot-cache", qos: .utility)

    init(directory: URL? = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first) {
        self.directory = directory
    }

    func load(for userID: UUID) -> Data? {
        guard let url = url(for: userID) else { return nil }
        return queue.sync { try? Data(contentsOf: url) }
    }

    /// Returns immediately; encoding and writing happen on the queue.
    func save(for userID: UUID, encode: @escaping @Sendable () -> Data?) {
        guard let url = url(for: userID) else { return }
        queue.async {
            guard let data = encode() else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Deletes every user's snapshot apart from `keptUserID`'s, including ones
    /// earlier app versions left behind at sign-out. Only files named exactly
    /// `snapshot-<uuid>.json` are touched.
    func removeAll(except keptUserID: UUID? = nil) {
        guard let directory else { return }
        queue.sync {
            let files = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil
            )) ?? []
            for file in files {
                guard let owner = Self.owner(ofFileNamed: file.lastPathComponent),
                      owner != keptUserID
                else { continue }
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    private func url(for userID: UUID) -> URL? {
        directory?.appending(path: Self.prefix + userID.uuidString + Self.suffix)
    }

    private static func owner(ofFileNamed name: String) -> UUID? {
        guard name.hasPrefix(prefix), name.hasSuffix(suffix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(prefix.count).dropLast(suffix.count)))
    }
}
