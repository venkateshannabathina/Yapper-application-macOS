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
    /// Sparkle keeps only a weak reference to its delegate.
    private let channels = Channels()
    #endif

    func start() {
        #if canImport(Sparkle)
        let info = Bundle.main.infoDictionary ?? [:]
        guard controller == nil, (info["SUFeedURL"] as? String)?.isEmpty == false,
              (info["SUPublicEDKey"] as? String)?.isEmpty == false else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: channels, userDriverDelegate: nil)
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

#if canImport(Sparkle)
/// Which appcast channels this copy takes updates from. Stable releases are on the default
/// channel, which every copy sees; previews built by `./release.sh preview` are also on
/// "preview", which only previews (Info.plist `YapperUpdateChannel`, set by build.sh) see.
/// So a preview is never installed on a stable user's Mac.
private final class Channels: NSObject, SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let channel = Bundle.main.object(forInfoDictionaryKey: "YapperUpdateChannel") as? String
        return channel.map { [$0] } ?? []
    }
}
#endif
