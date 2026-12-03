import Foundation
import Observation

/// Window-level UI state shared by the toolbar, sidebar and dictation thread.
@MainActor @Observable
final class Store {
    static let shared = Store()

    var sidebarVisible = true
    /// When true, the main window shows the settings pages (with a back button) in place of the thread.
    var showingSettings = false
    /// The dictation picked in the sidebar; the thread scrolls to it.
    var focusedEntry: TranscriptEntry.ID?
}
