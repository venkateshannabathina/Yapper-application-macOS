import AppKit
import os

/// Offers once to move Yapper into Applications (see AppLocation for why). The copy keeps the
/// same signature and app ID, so macOS keeps its permissions; then the moved copy opens and
/// this one quits. Release builds only: development builds run from build/.
@MainActor enum AppMover {
    private static let declinedKey = "moveToApplicationsDeclined"
    private static let log = Logger(subsystem: "studio.yapper.local", category: "AppMover")

    static func offerIfNeeded() {
        let here = Bundle.main.bundleURL
        let place = AppLocation.place(of: here.path, home: NSHomeDirectory())
        guard AppLocation.shouldOffer(place, declined: UserDefaults.standard.bool(forKey: declinedKey)) else { return }
        let alert = NSAlert()
        alert.messageText = "Move Yapper to Applications?"
        alert.informativeText = "Yapper can only update itself from the Applications folder. Opened from here, every new version has to be downloaded and set up again."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else {
            UserDefaults.standard.set(true, forKey: declinedKey); return
        }
        if let problem = move(here) {
            let failed = NSAlert()
            failed.messageText = "Yapper couldn't move itself"
            failed.informativeText = "\(problem)\n\nQuit Yapper and drag it into Applications in Finder."
            failed.runModal()
        }
    }

    /// Nil when the moved copy is opening and this one is quitting.
    private static func move(_ source: URL) -> String? {
        let files = FileManager.default
        let folders = [URL(fileURLWithPath: "/Applications"),
                       URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Applications")]
        var lastError = "No Applications folder could be written to."
        for folder in folders {
            let target = folder.appendingPathComponent(source.lastPathComponent)
            do {
                try files.createDirectory(at: folder, withIntermediateDirectories: true)
                // An older Yapper already there goes to the Trash, so nothing is lost.
                if files.fileExists(atPath: target.path) { try files.trashItem(at: target, resultingItemURL: nil) }
                try files.copyItem(at: source, to: target)
            } catch {
                lastError = error.localizedDescription
                log.error("Move to \(folder.path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
                continue
            }
            // The person already allowed this download once; don't make macOS ask again.
            let xattr = Process()
            xattr.executableURL = URL(fileURLWithPath: "/usr/bin/xattr")
            xattr.arguments = ["-dr", "com.apple.quarantine", target.path]
            try? xattr.run(); xattr.waitUntilExit()
            // Open the moved copy once this one has quit, so both never answer the shortcuts.
            let relaunch = Process()
            relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
            relaunch.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", target.path]
            do { try relaunch.run() } catch { return error.localizedDescription }
            log.notice("Moved to \(target.path, privacy: .public)")
            NSApp.terminate(nil)
            return nil
        }
        return lastError
    }
}
