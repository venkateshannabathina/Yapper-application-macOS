import Foundation

/// The signed-in session, kept in session.json in Yapper's own data folder (DataFolder):
/// readable and writable only by your Mac account (0600, inside a 0700 folder).
///
/// Not the Keychain: builds signed without an Apple developer team (Yapper Local Dev, preview
/// releases) are trusted by the Keychain one exact build at a time, so macOS asked for the login
/// password after every rebuild and every update just to read Yapper's own sign-in.
enum SessionFile {
    static func url(in folder: URL = DataFolder.url()) -> URL { folder.appendingPathComponent("session.json") }

    static func load(from folder: URL = DataFolder.url()) -> AccountSession? {
        guard let data = try? Data(contentsOf: url(in: folder)) else { return nil }
        return try? JSONDecoder().decode(AccountSession.self, from: data)
    }

    static func save(_ session: AccountSession, in folder: URL = DataFolder.url()) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(session)
        // Written beside it with owner-only access first, then swapped in, so the file is never
        // readable by others or half-written, even for a moment.
        let temp = folder.appendingPathComponent(".session-\(UUID().uuidString).json")
        guard files.createFile(atPath: temp.path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw AuthError(message: "Couldn't save the sign-in.")
        }
        guard rename(temp.path, url(in: folder).path) == 0 else {
            try? files.removeItem(at: temp)
            throw AuthError(message: "Couldn't save the sign-in.")
        }
    }

    static func delete(from folder: URL = DataFolder.url()) {
        try? FileManager.default.removeItem(at: url(in: folder))
    }
}
