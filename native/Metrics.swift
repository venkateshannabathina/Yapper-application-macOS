import SwiftUI

/// Every value here was measured from the shipped Siri AI app (macOS 27.2, build 26B131,
/// `/System/Applications/Siri AI.app`, bundle id com.apple.campo) at its default 914×680 window.
/// Geometry: accessibility frames of the live window. Colors: sRGB samples of a @2x window capture.
/// Fonts: SF sizes fitted to measured text widths. See docs/SPEC.md for the evidence trail.
enum M {
    // Window
    static let windowSize = CGSize(width: 914, height: 680)
    static let toolbarHeight: CGFloat = 52          // AXToolbar 0,0 914×52
    static let topBlurHeight: CGFloat = 64           // blur clears just below the toolbar band
    static let topBlurSolid: CGFloat = 30            // fully blurred near the window edge

    // Sidebar
    static let sidebarWidth: CGFloat = 336          // AXOutline 0,52 336×612
    static let rowWidth: CGFloat = 319              // AXOutlineRow width (scroller occupies 318…336)
    static let cellInset: CGFloat = 10              // AXCell x = 10, width 299
    static let cellWidth: CGFloat = 299
    static let textInset: CGFloat = 8               // title x = 18 → 10 + 8
    static let sectionHeaderHeight: CGFloat = 20    // first header row 52…72
    static let sectionHeaderX: CGFloat = 14         // AXHeading x = 14
    static let conversationRowHeight: CGFloat = 80  // rows 72,152,232,…
    static let selectionRadius: CGFloat = 11        // fitted from @2x corner (≈22 px)
    static let titleSubtitleSpacing: CGFloat = 1

    // Toolbar controls (centers, window coordinates)
    static let glassButtonDiameter: CGFloat = 36
    static let sidebarToggleCenter = CGPoint(x: 112, y: 26)  // 40 pt right of the zoom light (72)
    static let newConversationCollapsedCenter = CGPoint(x: 156, y: 26) // next to the toggle when the sidebar is hidden
    static let displayModeCenter = CGPoint(x: 310, y: 26)   // AXMenuButton 292,8 36×36
    static let newConversationCenter = CGPoint(x: 362, y: 26) // visual circle 345…380
    static let settingsTrailingCenter: CGFloat = 26           // AXSearchField 869,7 38×38 → 914-888

    // Conversation pane
    // Reading column, measured from four window sizes of the original: the column is at most
    // ≈600 pt wide and centred in the pane (equal side margins of 134 and 287 pt when wide);
    // when narrow it keeps 30 pt margins (text x = 366 at 914 pt). Answer text wraps to the column.
    static let columnMaxWidth: CGFloat = 600
    static let columnMinMargin: CGFloat = 30
    static let bubbleColumnInset: CGFloat = 4      // bubble body ends at 880, column at 884 (914 pt window)
    static func columnWidth(forPane width: CGFloat) -> CGFloat {
        max(0, min(width - 2 * columnMinMargin, columnMaxWidth))
    }
    static let bubbleTop: CGFloat = 52             // bubble 52…85
    static let bubbleHeight: CGFloat = 33
    static let bubbleHPad: CGFloat = 12
    static let answerTop: CGFloat = 135            // AXTextArea y = 134
    static let answerToListGap: CGFloat = 11       // answer ends ≈178, first link row 189
    static let listRowPitch: CGFloat = 33          // links at 189, 222, 255, 288
    static let listRowHeight: CGFloat = 22
    static let listTextIndent: CGFloat = 22        // link x = 388 = 366 + 22
    static let bulletDiameter: CGFloat = 6.5
    static let listToSourcesGap: CGFloat = 15      // last row ends 310, sources at 324
    static let chipHeight: CGFloat = 23
    static let chipHPad: CGFloat = 8
    static let chipSpacing: CGFloat = 3
    static let footerBaselineFromBottom: CGFloat = 23 // footer text 644…657 in 680 window
}

enum Palette {
    static func hex(_ v: UInt32) -> Color {
        Color(.sRGB, red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
    // True sRGB values: reference pixels inverted through this display's measured colour transform.
    static let sidebar = hex(0x332B29)
    static let content = hex(0x2B2929)
    static let divider = hex(0x514A49)
    static let selection = hex(0x544C4A)
    static let bubble = hex(0x3A3A3A)
    static let chip = hex(0x383434)
    static let bullet = hex(0x676666)
    static let rowTitle = hex(0xFFFEFF)
    static let secondary = hex(0x847F7D)
    static let answerText = hex(0xE1E1E1)
    static let bubbleText = hex(0xE4E4E4)
    static let chipText = hex(0xA9A8A8)
    static let footerText = hex(0xA8A6A6)
    static let toolbarGlyph = hex(0xE6E4E4)
}

enum Fonts {
    static let sectionHeader = Font.system(size: 13, weight: .semibold)
    static let rowTitle = Font.system(size: 13, weight: .semibold)
    static let rowSubtitle = Font.system(size: 12, weight: .regular)
    static let answer = Font.system(size: 18, weight: .regular)
    static let bubble = Font.system(size: 15.5, weight: .regular)
    static let chip = Font.system(size: 12, weight: .medium)
    static let footer = Font.system(size: 10, weight: .regular)
    static let toolbarGlyph = Font.system(size: 15, weight: .regular)
}
