import Foundation

/// Small JSON files in Application Support, one folder per user. Unlike
/// `SnapshotCache` these are the only copy of what the user typed, so they are
/// written before a call returns and the system never purges them.
struct UserFiles: Sendable {
    private let root: URL?

    init(folder: String, in directory: URL? = Self.applicationSupport) {
        root = directory?.appending(path: folder, directoryHint: .isDirectory)
    }

    static var applicationSupport: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    }

    /// Contents by file name. Files that can't be read are left out.
    func load(for userID: UUID) -> [String: Data] {
        guard let folder = folder(for: userID) else { return [:] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var result: [String: Data] = [:]
        for name in names {
            result[name] = try? Data(contentsOf: folder.appending(path: name))
        }
        return result
    }

    func write(_ data: Data, name: String, for userID: UUID) throws {
        guard let folder = folder(for: userID) else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Uploads can finish while the phone is locked, so the file has to stay
        // writable after the first unlock.
        try data.write(
            to: folder.appending(path: name),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication],
        )
    }

    func remove(name: String, for userID: UUID) {
        guard let folder = folder(for: userID) else { return }
        try? FileManager.default.removeItem(at: folder.appending(path: name))
    }

    func removeAll(for userID: UUID) {
        guard let folder = folder(for: userID) else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// Deletes the folders of every other user.
    func removeAll(except keptUserID: UUID) {
        guard let root else { return }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            guard let owner = UUID(uuidString: name), owner != keptUserID else { continue }
            removeAll(for: owner)
        }
    }

    private func folder(for userID: UUID) -> URL? {
        root?.appending(path: userID.uuidString, directoryHint: .isDirectory)
    }
}
