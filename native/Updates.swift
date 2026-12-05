import AppKit
#if canImport(Sparkle)
import Sparkle
#endif

/// Automatic updates through Sparkle (vendor/Sparkle, fetched by `./release.sh setup`).
/// Only release builds carry an `SUFeedURL` (release.sh sets it), so development builds
/// never offer to replace themselves with the published app. Each update is checked against
/// `SUPublicEDKey` before it is installed.
@MainActor final class Updates {
    static let shared = Updates()
    #if canImport(Sparkle)
    private var controller: SPUStandardUpdaterController?
    #endif

    func start() {
        #if canImport(Sparkle)
        let info = Bundle.main.infoDictionary ?? [:]
        guard controller == nil, (info["SUFeedURL"] as? String)?.isEmpty == false,
              (info["SUPublicEDKey"] as? String)?.isEmpty == false else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        #endif
    }

    /// "Check for Updates…" while the updater runs; Sparkle enables and disables it itself.
    func menuItem() -> NSMenuItem? {
        #if canImport(Sparkle)
        guard let controller else { return nil }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(SPUStandardUpdaterController.checkForUpdates(_:)), keyEquivalent: "")
        item.target = controller
        return item
        #else
        return nil
        #endif
    }
}
