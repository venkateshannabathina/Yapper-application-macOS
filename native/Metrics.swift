import SwiftUI

/// Every value here was measured from the shipped Siri AI app (macOS 27.2, build 26B131,
/// `/System/Applications/Siri AI.app`, bundle id com.apple.campo) at its default 914×680 window.
/// Geometry: accessibility frames of the live window. Colors: sRGB samples of a @2x window capture.
/// Fonts: SF sizes fitted to measured text widths. See docs/SPEC.md for the evidence trail.
enum M {
    // Window
    static let toolbarHeight: CGFloat = 52          // AXToolbar 0,0 914×52
    static let topBlurHeight: CGFloat = 64           // blur clears just below the toolbar band
    static let topBlurSolid: CGFloat = 30            // fully blurred near the window edge

    // Sidebar
    static let selectionRadius: CGFloat = 11        // fitted from @2x corner (≈22 px)

    // Toolbar controls (centers, window coordinates)
    static let glassButtonDiameter: CGFloat = 36
    static let sidebarToggleCenter = CGPoint(x: 112, y: 26)  // 40 pt right of the zoom light (72)

    // Conversation pane
    // Reading column, measured from four window sizes of the original: the column is at most
    // ≈600 pt wide and centred in the pane (equal side margins of 134 and 287 pt when wide);
    // when narrow it keeps 30 pt margins (text x = 366 at 914 pt). Answer text wraps to the column.
    static let columnMaxWidth: CGFloat = 600
    static let columnMinMargin: CGFloat = 30
    static let listToSourcesGap: CGFloat = 15      // last row ends 310, sources at 324
    static let chipHeight: CGFloat = 23
    static let chipHPad: CGFloat = 8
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
    static let chip = hex(0x383434)
    static let rowTitle = hex(0xFFFEFF)
    static let secondary = hex(0x847F7D)
    static let answerText = hex(0xE1E1E1)
    static let chipText = hex(0xA9A8A8)
    static let toolbarGlyph = hex(0xE6E4E4)
}

enum Fonts {
    static let rowTitle = Font.system(size: 13, weight: .semibold)
    static let answer = Font.system(size: 18, weight: .regular)
    static let chip = Font.system(size: 12, weight: .medium)
    static let toolbarGlyph = Font.system(size: 15, weight: .regular)
}
