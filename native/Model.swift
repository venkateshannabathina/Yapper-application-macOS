import Foundation
import Observation

/// Window-level UI state shared by the toolbar, sidebar and dictation thread.
/// (The current session is saved in the profile; FlowModel owns it.)
@MainActor @Observable
final class Store {
    static let shared = Store()

    var sidebarVisible = true
    /// When true, the main window shows the settings pages (with a back button) in place of the thread.
    var showingSettings = false
    /// The settings page last open, so returning from the permissions page lands back on it.
    var settingsTab: SettingsTab = .modes
    /// Settings → About's feedback form is open (also opened from the menus).
    var feedbackOpen = false
}
