import AppKit
import SwiftUI

/// The window's content: sign-in, first-run setup or the main window (rules in AppFlow.swift).
struct AppRootView: View {
    @ObservedObject var model: FlowModel
    var body: some View {
        // Light colours for the sign-in and setup pages' SwiftUI content only. Host owns the
        // window's appearance: `.preferredColorScheme` would also set it, and on closing restore
        // the light window after Host had switched it to dark, leaving the toolbar light.
        switch model.screen {
        case .signIn, .setup: OnboardingView(model: model).environment(\.colorScheme, .light)
        case .main: RootView().environment(Store.shared).environmentObject(model)
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @EnvironmentObject private var model: FlowModel
    @State private var settings = YapperSettingsStore.shared

    var body: some View {
        ZStack {
            if store.showingSettings {
                SettingsWindow(embedded: true)
                    .environment(settings)
                    // Back button, same glass style and leading slot as the sidebar toggle.
                    .overlay(alignment: .topLeading) {
                        Button {
                            withAnimation(.smooth(duration: 0.28)) { store.showingSettings = false }
                        } label: {
                            GlassGlyph(systemName: "chevron.backward")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .help("Back")
                        .accessibilityLabel("Back")
                        .padding(.leading, M.sidebarToggleCenter.x - M.glassButtonDiameter / 2)
                        .padding(.top, M.sidebarToggleCenter.y - M.glassButtonDiameter / 2)
                    }
                    .transition(.opacity)
            } else {
                mainView.transition(.opacity)
            }
        }
        .ignoresSafeArea()
        // Short status messages (FlowModel.notify): sending failures, copies, permission hints.
        .overlay(alignment: .bottom) {
            if !model.toast.isEmpty {
                Text(model.toast)
                    .font(Fonts.chip)
                    .foregroundStyle(Palette.answerText)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(Palette.chip))
                    .padding(.bottom, 18)
                    .transition(.opacity)
                    .accessibilityAddTraits(.updatesFrequently)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.toast)
        // A permission switched off after setup: say so here rather than take the window over.
        .overlay(alignment: .top) {
            if !store.showingSettings && !model.permissionsReady {
                PermissionBanner().padding(.top, 58).transition(.opacity)
            } else if !store.showingSettings, let pending = Updates.shared.pending {
                UpdateBanner(pending: pending).padding(.top, 58).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.permissionsReady)
        .animation(.easeOut(duration: 0.2), value: Updates.shared.pending)
        .frame(minWidth: 700, minHeight: 420)
    }

    private var mainView: some View {
        HStack(spacing: 0) {
            SidebarView()
                .frame(width: M.sidebarWidth)
                .frame(width: store.sidebarVisible ? M.sidebarWidth : 0, alignment: .leading)
                .clipped()
                .background(Palette.sidebar)
                // Hairline divider at x = 335.5 (device pixel 671 @2x), inside the sidebar's last half point.
                .overlay(alignment: .trailing) {
                    Rectangle()
                        .fill(Palette.divider)
                        .frame(width: 1 / (NSScreen.main?.backingScaleFactor ?? 2))
                }
            ConversationView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Palette.content)
        }
        .overlay(alignment: .top) {
            // macOS 26 blurs content under the toolbar itself (toolbarTopEdge). Its header
            // material would also lay a cool blue-grey tint over the warm window: an extra shade.
            if #available(macOS 26.0, *) { EmptyView() }
            else { TopEdgeBlur().frame(height: M.topBlurHeight) }
        }
        .overlay(alignment: .topLeading) { ToolbarControls() }
    }
}

/// What's switched off and what that stops, with Fix opening the permissions page.
private struct PermissionBanner: View {
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color(red: 1, green: 0.78, blue: 0.3))
            Text(Self.message(model.missingPermissions))
                .font(Fonts.chip)
                .foregroundStyle(Palette.answerText)
            Button("Fix") { model.requestSetup() }
                .buttonStyle(SoftButtonStyle())
                .accessibilityLabel("Fix permissions")
        }
        .padding(.leading, 14).padding(.trailing, 5).padding(.vertical, 5)
        .background(Capsule().fill(Palette.chip))
        .accessibilityElement(children: .contain)
    }

    static func message(_ missing: [String]) -> String {
        guard missing.count == 1, let name = missing.first else {
            return "\(missing.count) permissions are off, so dictation won't fully work."
        }
        let effect = ["Microphone": "Yapper can't hear you", "Speech Recognition": "Yapper can't transcribe",
                      "Accessibility": "Yapper can't type for you", "Input Monitoring": "your shortcut won't work"][name] ?? "dictation won't fully work"
        return "\(name) is off, so \(effect)."
    }
}

/// A newer Yapper: ready to install with a restart, or (automatic install off) on the website.
private struct UpdateBanner: View {
    let pending: Updates.Pending

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Color(red: 0.45, green: 0.75, blue: 1))
            Text(Self.message(pending))
                .font(Fonts.chip)
                .foregroundStyle(Palette.answerText)
            if case .downloading = pending {} else {
                Button(Self.action(pending)) { Updates.shared.update() }
                    .buttonStyle(SoftButtonStyle())
            }
        }
        .padding(.leading, 14).padding(.trailing, Self.hasButton(pending) ? 5 : 14).padding(.vertical, 5)
        .background(Capsule().fill(Palette.chip))
        .accessibilityElement(children: .contain)
    }

    static func message(_ pending: Updates.Pending) -> String {
        switch pending {
        case .ready(let version): "Yapper \(version) is ready to install."
        case .available(let version): "Yapper \(version) is available."
        case .downloading(let version): "Downloading Yapper \(version)…"
        }
    }
    static func hasButton(_ pending: Updates.Pending) -> Bool {
        if case .downloading = pending { return false }
        return true
    }
    static func action(_ pending: Updates.Pending) -> String {
        if case .ready = pending { return "Restart to Update" }
        return "Update"
    }
}

/// Toolbar controls positioned to the measured centres (see Metrics.swift).
private struct ToolbarControls: View {
    @Environment(Store.self) private var store
    @EnvironmentObject private var model: FlowModel

    var body: some View {
        GeometryReader { geo in
            Button {
                withAnimation(.smooth(duration: 0.3)) { store.sidebarVisible.toggle() }
            } label: {
                GlassGlyph(systemName: "sidebar.left")
            }
            .buttonStyle(.plain)
            .keyboardShortcut("s", modifiers: [.control, .command])
            .help(store.sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
            .accessibilityLabel(store.sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
            .position(M.sidebarToggleCenter)

            // Starts an empty session beside the sidebar toggle.
            Button {
                withAnimation(.smooth(duration: 0.2)) { model.newSession() }
            } label: {
                GlassGlyph(systemName: "square.and.pencil")
            }
            .buttonStyle(.plain)
            .help("New Session (⌘N)")
            .accessibilityLabel("New Session")
            .position(x: M.sidebarToggleCenter.x + M.glassButtonDiameter + 8, y: M.sidebarToggleCenter.y)

            // Flips the main window to the settings pages in place (RootView shows the back button).
            Button {
                withAnimation(.smooth(duration: 0.28)) { store.showingSettings = true }
            } label: {
                GlassGlyph(systemName: "gearshape")
            }
                .buttonStyle(.plain)
                .keyboardShortcut(",", modifiers: .command)
                .help("Settings")
                .accessibilityLabel("Settings")
                .position(x: geo.size.width - M.settingsTrailingCenter, y: M.sidebarToggleCenter.y)
        }
        .frame(height: M.toolbarHeight)
    }
}

private struct GlassGlyph: View {
    let systemName: String
    var body: some View {
        let glyph = Image(systemName: systemName)
            .font(Fonts.toolbarGlyph)
            .foregroundStyle(Palette.toolbarGlyph)
            .frame(width: M.glassButtonDiameter, height: M.glassButtonDiameter)
            .contentShape(Circle())
        if #available(macOS 26.0, *) {
            glyph.glassEffect(.regular.interactive(), in: Circle())
        } else {
            glyph.background(.ultraThinMaterial, in: Circle())   // pre-macOS 26 fallback
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

/// Progressive blur along the whole top edge, matching the original: content passing under the
/// toolbar is fully blurred at the window edge and clears just below the 52 pt band.
/// Implemented as a within-window visual-effect view faded by a gradient mask.
struct TopEdgeBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = PassthroughEffectView()
        v.appearance = NSAppearance(named: .darkAqua)   // the main window is always dark
        v.material = .headerView
        v.blendingMode = .withinWindow
        v.state = .active
        v.maskImage = Self.mask
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}

    /// Opaque for the top `solid` fraction, then fading to clear (resizable vertically).
    static let mask: NSImage = {
        let h: CGFloat = M.topBlurHeight
        let img = NSImage(size: NSSize(width: 1, height: h), flipped: true) { r in
            let g = NSGradient(colorsAndLocations:
                (.black, 0), (.black, M.topBlurSolid / h), (.black.withAlphaComponent(0.55), 0.82), (.clear, 1))!
            g.draw(in: r, angle: 90)
            return true
        }
        img.capInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        img.resizingMode = .stretch
        return img
    }()
}

private final class PassthroughEffectView: NSVisualEffectView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
