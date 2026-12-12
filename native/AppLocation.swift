import Foundation

/// Where this copy of Yapper runs from. Auto-updates replace the app in place, which only
/// works from an Applications folder: a copy opened from the DMG or from Downloads runs from a
/// read-only hidden copy macOS makes (App Translocation), so it can't update itself and every
/// new version had to be downloaded and set up from the start. Tested in
/// tests/app-location-check.swift; the move itself is AppMover (AppMover.swift).
enum AppLocation {
    enum Place: Equatable { case applications, translocated, diskImage, elsewhere }

    static func place(of path: String, home: String) -> Place {
        let path = (path as NSString).standardizingPath
        if path.contains("/AppTranslocation/") { return .translocated }
        if path.hasPrefix("/Volumes/") { return .diskImage }
        let folders = ["/Applications/", (home as NSString).appendingPathComponent("Applications") + "/"]
        if folders.contains(where: { path.hasPrefix($0) }) { return .applications }
        return .elsewhere
    }

    /// Offer the move for anything outside an Applications folder, unless the person said no.
    static func shouldOffer(_ place: Place, declined: Bool) -> Bool {
        place != .applications && !declined
    }
}
