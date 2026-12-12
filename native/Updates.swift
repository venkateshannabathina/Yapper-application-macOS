import AppKit
import Observation
#if canImport(Sparkle)
import Sparkle
#endif

/// Automatic updates through Sparkle (vendor/Sparkle, fetched by `./release.sh setup`).
/// Only release builds carry an `SUFeedURL` (release.sh sets it), so development builds
/// never offer to replace themselves with the published app. Each update is checked against
/// `SUPublicEDKey` before it is installed. Sparkle downloads only the changed files (a delta)
/// when the feed has one, and replaces the app in place, so settings, sign-in and macOS
/// permissions stay as they were.
///
/// Settings → About reads this object; it is the only owner of update state.
@MainActor @Observable final class Updates {
    static let shared = Updates()

    /// The updater runs (a release build with a feed). False in development builds.
    private(set) var available = false
    /// Sparkle is ready for a check (false while one is already under way).
    private(set) var canCheck = false
    private(set) var lastChecked: Date?

    /// What the last check found. Yapper rarely quits (it lives in the menu bar), and Sparkle
    /// installs a downloaded update only when the app quits, so without saying so an update
    /// could sit there for weeks. The main window and Settings → About show this.
    enum Pending: Equatable {
        /// Newer version on the website, not downloaded (automatic install is off).
        case available(String)
        /// Being downloaded in the background (automatic install is on); nothing to press yet.
        case downloading(String)
        /// Downloaded and checked; a restart installs it.
        case ready(String)
    }
    private(set) var pending: Pending?
    #if canImport(Sparkle)
    @ObservationIgnored private var installNow: (() -> Void)?
    #endif

    #if canImport(Sparkle)
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    /// Sparkle keeps only a weak reference to its delegate.
    @ObservationIgnored private let events = UpdaterEvents()
    @ObservationIgnored private var watches: [NSKeyValueObservation] = []
    #endif

    func start() {
        #if canImport(Sparkle)
        let info = Bundle.main.infoDictionary ?? [:]
        guard controller == nil, (info["SUFeedURL"] as? String)?.isEmpty == false,
              (info["SUPublicEDKey"] as? String)?.isEmpty == false else { return }
        events.found = { [weak self] version in
            Task { @MainActor in
                guard let self else { return }
                if case .ready = self.pending { return }
                self.pending = self.installAutomatically ? .downloading(version) : .available(version)
            }
        }
        events.ready = { [weak self] version, install in
            Task { @MainActor in self?.pending = .ready(version); self?.installNow = install }
        }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: events, userDriverDelegate: nil)
        self.controller = controller
        available = true
        let updater = controller.updater
        canCheck = updater.canCheckForUpdates
        lastChecked = updater.lastUpdateCheckDate
        watches = [
            updater.observe(\.canCheckForUpdates, options: [.new]) { [weak self] updater, _ in
                let value = updater.canCheckForUpdates
                Task { @MainActor in self?.canCheck = value }
            },
            updater.observe(\.lastUpdateCheckDate, options: [.new]) { [weak self] updater, _ in
                let value = updater.lastUpdateCheckDate
                Task { @MainActor in self?.lastChecked = value }
            },
        ]
        #endif
    }

    /// Settings → About → Check for Updates: Sparkle shows what it finds, or "You're up to date".
    func checkNow() {
        #if canImport(Sparkle)
        controller?.checkForUpdates(nil)
        #endif
    }

    /// The banner's and About's button: restart into a downloaded update, or (when automatic
    /// install is off) let Sparkle show the update and download it.
    func update() {
        #if canImport(Sparkle)
        if case .ready = pending, let installNow { installNow(); return }
        controller?.checkForUpdates(nil)
        #endif
    }

    /// Install updates in the background (on by default, Info.plist `SUAutomaticallyUpdate`).
    var installAutomatically: Bool {
        get {
            #if canImport(Sparkle)
            access(keyPath: \.installAutomatically)
            return controller?.updater.automaticallyDownloadsUpdates ?? false
            #else
            return false
            #endif
        }
        set {
            #if canImport(Sparkle)
            withMutation(keyPath: \.installAutomatically) {
                controller?.updater.automaticallyChecksForUpdates = true
                controller?.updater.automaticallyDownloadsUpdates = newValue
            }
            #endif
        }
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
/// Sparkle's delegate: which channels this copy takes updates from, and what a check found.
/// Stable releases are on the default channel, which every copy sees; previews built by
/// `./release.sh preview` are also on "preview", which only previews (Info.plist
/// `YapperUpdateChannel`, set by build.sh) see. So a preview is never installed on a stable
/// user's Mac.
private final class UpdaterEvents: NSObject, SPUUpdaterDelegate {
    var found: (String) -> Void = { _ in }
    var ready: (String, @escaping () -> Void) -> Void = { _, _ in }

    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        let channel = Bundle.main.object(forInfoDictionaryKey: "YapperUpdateChannel") as? String
        return channel.map { [$0] } ?? []
    }
    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        found(item.displayVersionString)
    }
    /// Downloaded in the background and waiting for Yapper to quit. True: Yapper offers the
    /// restart itself (it still installs on quit if you never press it).
    func updater(_ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem, immediateInstallationBlock: @escaping () -> Void) -> Bool {
        ready(item.displayVersionString, immediateInstallationBlock)
        return true
    }
}
#endif
