import SwiftUI

/// The main window's sidebar: the three pages, and Settings at the bottom.
/// The toolbar's sidebar button hides it completely and brings it back.
struct SidebarView: View {
    @Environment(Store.self) private var store
    static let expandedWidth: CGFloat = 216
    private let expanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: M.toolbarHeight + 4)   // below the traffic lights and toolbar buttons
            Color.clear.frame(height: 8)
            ForEach(MainPage.allCases) { page in
                SidebarItem(title: page.title, symbol: page.symbol, selected: store.page == page, expanded: expanded) {
                    store.page = page
                }
            }
            Spacer(minLength: 12)
            SidebarItem(title: "Settings", symbol: "gearshape", selected: false, expanded: expanded) {
                withAnimation(.smooth(duration: 0.28)) { store.showingSettings = true }
            }
            .keyboardShortcut(",", modifiers: .command)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 12)
        .frame(width: Self.expandedWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
    }
}

/// One row: an icon, and its short name while the sidebar is open.
private struct SidebarItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    let expanded: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if symbol == TeleprompterGlyph.symbolName { TeleprompterGlyph().frame(width: 16, height: 13) }
                    else { Image(systemName: symbol).font(.system(size: 15)) }
                }
                .frame(width: 20)
                if expanded {
                    Text(title).font(Fonts.rowTitle).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(Palette.rowTitle)
            .padding(.horizontal, 12)
            .frame(width: expanded ? nil : 44, height: 36, alignment: expanded ? .leading : .center)
            .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: M.selectionRadius, style: .continuous)
                    .fill(selected ? Palette.selection : (hovering ? Palette.selection.opacity(0.5) : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: M.selectionRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(expanded ? "" : title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

extension View {
    /// Lets content scroll under the 52 pt toolbar band, blurred there; the resting first
    /// item still starts at y = 52. macOS 26 blurs it with the system's soft edge, which shows
    /// nothing while nothing is under the toolbar; older systems use `TopEdgeBlur`.
    @ViewBuilder func toolbarTopEdge() -> some View {
        if #available(macOS 26.0, *) {
            self.safeAreaBar(edge: .top, spacing: 0) {
                Color.clear.frame(height: M.toolbarHeight)
            }
            .scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self.contentMargins(.top, M.toolbarHeight, for: .scrollContent)   // pre-macOS 26
        }
    }

    /// Exact 13 pt preview line pitch on macOS 26+; tight line spacing before that.
    @ViewBuilder func previewLineHeight() -> some View {
        if #available(macOS 26.0, *) { self.lineHeight(.exact(points: 13)) } else { self.lineSpacing(-1) }
    }
}

/// The teleprompter's mark, the same one the recording pill draws (BarSurface): a rounded page
/// with two full lines and a short one.
struct TeleprompterGlyph: View {
    static let symbolName = "yapper.teleprompter"
    var lineWidth: CGFloat = 1.4
    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height, s = w / 12
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 2 * s, style: .continuous).stroke(lineWidth: lineWidth)
                Path { p in
                    for (i, length) in [7.0, 7.0, 4.5].enumerated() {
                        let y = h / 2 - 2.4 * s + CGFloat(i) * 2.4 * s
                        p.move(to: CGPoint(x: w / 2 - 3.5 * s, y: y))
                        p.addLine(to: CGPoint(x: w / 2 - 3.5 * s + CGFloat(length) * s, y: y))
                    }
                }
                .stroke(style: StrokeStyle(lineWidth: lineWidth * 0.85, lineCap: .round))
            }
        }
        .accessibilityHidden(true)
    }
}
