import Foundation

// The sign-in is saved privately, survives a relaunch, replaces itself cleanly and is removed on
// sign-out. No Keychain is involved, so nothing can ask for the login password.
@main struct SessionFileCheck {
    static func main() {
        let files = FileManager.default
        let folder = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("yapper-session-\(UUID().uuidString)")
        defer { try? files.removeItem(at: folder) }

        assert(SessionFile.load(from: folder) == nil)   // never signed in

        let first = AccountSession(tokens: AuthTokens(accessToken: "a1", refreshToken: "r1", expiresAt: Date(timeIntervalSince1970: 2_000_000_000), idToken: nil),
                                   user: AccountUser(id: "auth0|1", email: "person@example.com", name: "Person"))
        try! SessionFile.save(first, in: folder)
        assert(SessionFile.load(from: folder) == first)

        // Only this Mac account can read it, and the folder is private too.
        let mode = (try! files.attributesOfItem(atPath: SessionFile.url(in: folder).path)[.posixPermissions] as! NSNumber).intValue
        assert(mode & 0o777 == 0o600, "session.json is \(String(mode, radix: 8))")
        let folderMode = (try! files.attributesOfItem(atPath: folder.path)[.posixPermissions] as! NSNumber).intValue
        assert(folderMode & 0o077 == 0, "folder is \(String(folderMode, radix: 8))")

        // A refreshed token replaces the old one, with no temporary files left behind.
        var refreshed = first
        refreshed.tokens.accessToken = "a2"
        try! SessionFile.save(refreshed, in: folder)
        assert(SessionFile.load(from: folder) == refreshed)
        assert(try! files.contentsOfDirectory(atPath: folder.path) == ["session.json"])

        // A damaged file reads as signed out rather than crashing.
        try! Data("not json".utf8).write(to: SessionFile.url(in: folder))
        assert(SessionFile.load(from: folder) == nil)

        // Signing out removes it.
        try! SessionFile.save(first, in: folder)
        SessionFile.delete(from: folder)
        assert(SessionFile.load(from: folder) == nil && !files.fileExists(atPath: SessionFile.url(in: folder).path))

        print("PASS session file: private (0600), survives relaunch, replaced cleanly, removed on sign-out; no Keychain")
    }
}
