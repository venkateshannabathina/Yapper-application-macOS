import SwiftUI

/// The main window's sidebar: the Yapper logo, the three pages, and Settings at the bottom.
/// The button beside the logo folds it to icons only; the hand (or the button) opens it again.
struct SidebarView: View {
    @Environment(Store.self) private var store
    static let expandedWidth: CGFloat = 220
    static let collapsedWidth: CGFloat = 68

    private var expanded: Bool { store.sidebarVisible }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: M.toolbarHeight - 8)   // clear of the window's traffic lights
            header.padding(.bottom, 18)
            VStack(spacing: 4) {
                ForEach(MainPage.allCases) { page in
                    SidebarItem(title: page.title, symbol: page.symbol, selected: store.page == page, expanded: expanded) {
                        store.page = page
                    }
                }
            }
            Spacer(minLength: 12)
            Rectangle().fill(Palette.divider).frame(height: 1).padding(.horizontal, 6).padding(.bottom, 8)
            SidebarItem(title: "Settings", symbol: "gearshape", selected: false, expanded: expanded) {
                withAnimation(.smooth(duration: 0.28)) { store.showingSettings = true }
            }
            .keyboardShortcut(",", modifiers: .command)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 12)
        .frame(width: expanded ? Self.expandedWidth : Self.collapsedWidth, alignment: .leading)
        .frame(maxHeight: .infinity)
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Palette.divider).frame(width: 1 / (NSScreen.main?.backingScaleFactor ?? 2))
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if expanded {
                logo
                Text("Yapper").font(.system(size: 19, weight: .bold)).foregroundStyle(Palette.rowTitle)
                Spacer(minLength: 0)
                Button(action: toggle) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(Palette.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: [.control, .command])
                .help("Hide Sidebar")
                .accessibilityLabel("Hide Sidebar")
            } else {
                // Folded: the hand opens the sidebar again.
                Button(action: toggle) {
                    logo.frame(width: 44, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("s", modifiers: [.control, .command])
                .help("Show Sidebar")
                .accessibilityLabel("Show Sidebar")
            }
        }
        .frame(height: 36)
        .padding(.leading, expanded ? 6 : 0)
    }

    @ViewBuilder private var logo: some View {
        if let logo = Self.logo {
            Image(nsImage: logo).resizable().interpolation(.high)
                .renderingMode(.template).foregroundStyle(Palette.rowTitle)
                .frame(width: 28, height: 28)
        } else {
            Image(systemName: "hand.raised").font(.system(size: 20)).foregroundStyle(Palette.rowTitle)
        }
    }

    private func toggle() { withAnimation(.smooth(duration: 0.25)) { store.sidebarVisible.toggle() } }

    static let logo: NSImage? = {
        let image = Bundle.main.url(forResource: "YapperLogo", withExtension: "png").flatMap { NSImage(contentsOf: $0) }
        image?.isTemplate = true
        return image
    }()
}

/// One row: an icon, and its name while the sidebar is open. Selected rows sit on a soft fill.
private struct SidebarItem: View {
    let title: String
    let symbol: String
    let selected: Bool
    let expanded: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 22)
                if expanded {
                    Text(title).font(.system(size: 14.5, weight: .medium)).lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .foregroundStyle(Palette.rowTitle)
            .padding(.horizontal, 11)
            .frame(width: expanded ? nil : 44, height: 38, alignment: expanded ? .leading : .center)
            .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Palette.selection : (hovering ? Palette.selection.opacity(0.55) : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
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
}
