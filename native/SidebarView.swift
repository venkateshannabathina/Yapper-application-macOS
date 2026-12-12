import SwiftUI

/// The main window's sidebar: the Yapper hand, the three pages, and Settings at the bottom.
/// The toolbar's sidebar button folds it to icons only and opens it again.
struct SidebarView: View {
    @Environment(Store.self) private var store
    static let expandedWidth: CGFloat = 130
    static let collapsedWidth: CGFloat = 68
    private var expanded: Bool { store.sidebarVisible }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.clear.frame(height: M.toolbarHeight + 4)   // below the traffic lights and toolbar buttons
            logo.frame(width: 44, height: 40).padding(.bottom, 12)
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
        .frame(width: expanded ? Self.expandedWidth : Self.collapsedWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
    }

    @ViewBuilder private var logo: some View {
        if let image = Self.logoImage {
            Image(nsImage: image).resizable().interpolation(.high)
                .renderingMode(.template).foregroundStyle(Palette.rowTitle)
                .frame(width: 30, height: 30)
                .accessibilityLabel("Yapper")
        }
    }

    static let logoImage: NSImage? = {
        let image = Bundle.main.url(forResource: "YapperLogo", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        image?.isTemplate = true
        return image
    }()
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
                Image(systemName: symbol).font(.system(size: 15)).frame(width: 20)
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
