import Foundation
import Observation

/// Window-level UI state shared by the toolbar, sidebar and dictation thread.
/// (The current session is saved in the profile; FlowModel owns it.)
@MainActor @Observable
final class Store {
    static let shared = Store()

    /// The sidebar shows names beside its icons; collapsed, only the icons.
    var sidebarVisible = true
    /// The page beside the sidebar.
    var page: MainPage = .home
    /// When true, the main window shows the settings pages (with a back button) in place of the thread.
    var showingSettings = false
    /// The settings page last open, so returning from the permissions page lands back on it.
    var settingsTab: SettingsTab = .modes
    /// Settings → About's feedback form is open (also opened from the menus).
    var feedbackOpen = false
}

/// The main window's pages, in sidebar order.
enum MainPage: String, CaseIterable, Identifiable {
    case home, live, teleprompter
    var id: Self { self }
    var title: String {
        switch self {
        case .home: "Home"
        case .live: "Live dictate"
        case .teleprompter: "Teleprompter"
        }
    }
    var symbol: String {
        switch self {
        case .home: "square.grid.2x2"
        case .live: "record.circle"
        case .teleprompter: TeleprompterGlyph.symbolName
        }
    }
}
