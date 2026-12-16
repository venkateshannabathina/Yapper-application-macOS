import AppKit
import QuartzCore
import Combine
import SwiftUI

/// The floating prompter: a black card under the notch, above every app and on every Space,
/// hidden from screen sharing unless you choose otherwise. It never takes focus from the app
/// you're recording in. Size and place are remembered.
@MainActor
final class PrompterWindow {
    private let model: TeleprompterModel
    private lazy var panel: PrompterPanel = makePanel()

    init(model: TeleprompterModel) { self.model = model }

    private func makePanel() -> PrompterPanel {
        let panel = PrompterPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 250),
                                  styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.minSize = NSSize(width: 320, height: 150)
        let host = NSHostingView(rootView: PrompterView(model: model))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.onKey = { [weak self] key in self?.handle(key) ?? false }
        if !panel.setFrameUsingName(Self.frameName) { placeUnderNotch(panel) }
        panel.setFrameAutosaveName(Self.frameName)
        return panel
    }
    private static let frameName = "YapperTeleprompter"

    /// Top centre of the screen with the pointer, just below the notch or menu bar.
    private func placeUnderNotch(_ panel: NSPanel) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        guard let screen else { return }
        let size = panel.frame.size
        let top = screen.frame.maxY - max(screen.safeAreaInsets.top, NSStatusBar.system.thickness) - 6
        panel.setFrameOrigin(NSPoint(x: screen.frame.midX - size.width / 2, y: top - size.height))
    }

    private var morph: MorphWindow?
    private var bigFrom: NSRect?

    func show() {
        applySharing()
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        let reveal = { [weak self] in
            guard let self else { return }
            self.panel.orderFrontRegardless()   // above the growing shape
            NSAnimationContext.runAnimationGroup { c in c.duration = 0.18; self.panel.animator().alphaValue = 1 }
            self.followMouse(self.model.followMouse)
        }
        if let pill = model.pillRect(), !reduceMotion {
            runMorph(from: pill, to: panel.frame, opening: true, done: reveal)
        } else { reveal() }
    }
    func hide() {
        followMouse(false)
        let target = panel.frame
        NSAnimationContext.runAnimationGroup({ c in c.duration = 0.12; panel.animator().alphaValue = 0 }, completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.panel.orderOut(nil)
                self.panel.alphaValue = 1
                if let pill = self.model.pillRect(), !self.reduceMotion { self.runMorph(from: target, to: pill, opening: false) {} }
            }
        })
    }
    func applySharing() {
        panel.sharingType = model.hideFromSharing ? .none : .readOnly
        morph?.sharingType = panel.sharingType
        applyLook()
    }
    /// See-through cards drop the window shadow, which would otherwise outline an empty box.
    func applyLook() {
        panel.hasShadow = model.solidBackground
        panel.invalidateShadow()
    }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// The Dynamic Island move: a shape springs between the pill and the card, ending in the card's own look.
    private func runMorph(from: NSRect, to: NSRect, opening: Bool, done: @escaping () -> Void) {
        morph?.orderOut(nil)
        let screen = NSScreen.screens.first { $0.frame.intersects(to.union(from)) } ?? NSScreen.main
        guard let screen else { done(); return }
        let window = MorphWindow(frame: screen.frame)
        window.sharingType = panel.sharingType
        // The shape ends as the card looks now (solid colour or see-through glass), so there's no
        // black flash before a glass or white card appears.
        let color = NSColor(model.cardColor.color)
        window.card = color.withAlphaComponent(model.solidBackground ? model.backgroundOpacity : model.backgroundOpacity * 0.3).cgColor
        window.seeThrough = !model.solidBackground
        morph = window
        window.orderFrontRegardless()
        let local = { (r: NSRect) in r.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY) }
        window.animate(from: local(from), to: local(to), opening: opening) { [weak self, weak window] in
            MainActor.assumeIsolated {
                done()
                // Let the card fade in over the shape and the spring settle, then remove it.
                DispatchQueue.main.asyncAfter(deadline: .now() + (opening ? 0.6 : 0)) {
                    window?.orderOut(nil)
                    if self?.morph === window { self?.morph = nil }
                }
            }
        }
    }

    /// ⤢: fills most of the screen, and back.
    func toggleBig() {
        let next: NSRect
        if let from = bigFrom { next = from; bigFrom = nil }
        else {
            guard let screen = panel.screen ?? NSScreen.main else { return }
            bigFrom = panel.frame
            next = screen.visibleFrame.insetBy(dx: 60, dy: 40)
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.35
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            panel.animator().setFrame(next, display: true)
        }
    }

    /// Follow mouse, the way VoicePrompter does it: driven by the display's refresh (not a timer),
    /// keeping up even when the pointer moves fast or crosses the card, and click-through while it
    /// follows so the card never catches the pointer and sticks. Hold Option to stop it and reach
    /// the controls. A light spring (about 0.15 s) smooths it without lagging behind, positions are
    /// snapped to whole pixels, it stays on screen, and the position is saved once it stops rather
    /// than on every frame.
    func followMouse(_ on: Bool) {
        followLink?.invalidate(); followLink = nil
        panel.ignoresMouseEvents = false
        guard on, panel.isVisible, let view = panel.contentView else { saveFrame(); return }
        followPosition = panel.frame.origin
        followVelocity = .zero
        lastFollowFrame = 0
        panel.setFrameAutosaveName("")   // no defaults write on every frame
        let link = view.displayLink(target: FollowTarget(self), selector: #selector(FollowTarget.tick(_:)))
        link.add(to: .main, forMode: .common)
        followLink = link
    }
    private var followLink: CADisplayLink?
    private var followPosition = NSPoint.zero
    private var followVelocity = CGVector.zero
    private var lastFollowFrame: CFTimeInterval = 0

    fileprivate func followTick(_ link: CADisplayLink) {
        let holding = NSEvent.modifierFlags.contains(.option) || NSEvent.pressedMouseButtons != 0
        // Click-through while following; Option gives the card back to the pointer.
        if panel.ignoresMouseEvents == holding { panel.ignoresMouseEvents = !holding }
        let now = link.timestamp
        let dt = lastFollowFrame == 0 ? 1.0 / 60 : min(1.0 / 20, now - lastFollowFrame)
        lastFollowFrame = now
        if holding { followPosition = panel.frame.origin; followVelocity = .zero; return }
        let mouse = NSEvent.mouseLocation, size = panel.frame.size
        // The card's top centre sits just under the pointer, where you're looking.
        var goal = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - 28 - size.height)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            let area = screen.visibleFrame
            goal.x = min(max(goal.x, area.minX), area.maxX - size.width)
            goal.y = min(max(goal.y, area.minY), area.maxY - size.height)
        }
        let omega = 2 * Double.pi / 0.15, steps = 3, h = dt / Double(steps)
        for _ in 0..<steps {
            let ax = -omega * omega * (followPosition.x - goal.x) - 2 * omega * followVelocity.dx
            let ay = -omega * omega * (followPosition.y - goal.y) - 2 * omega * followVelocity.dy
            followVelocity.dx += ax * h; followVelocity.dy += ay * h
            followPosition.x += followVelocity.dx * h; followPosition.y += followVelocity.dy * h
        }
        let scale = panel.backingScaleFactor
        let snapped = NSPoint(x: (followPosition.x * scale).rounded() / scale, y: (followPosition.y * scale).rounded() / scale)
        if snapped != panel.frame.origin { panel.setFrameOrigin(snapped) }
    }

    private func saveFrame() {
        guard panel.frameAutosaveName != Self.frameName else { return }
        panel.setFrameAutosaveName(Self.frameName)
        panel.saveFrame(usingName: Self.frameName)
    }

    private func handle(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 49: model.togglePlay(); return true                                   // space
        case 53: model.close(); return true                                        // esc
        case 126: model.jump(to: max(0, model.follower.current - 8)); return true  // up
        case 125: model.jump(to: model.follower.current + 8); return true          // down
        default: break
        }
        if event.modifierFlags.contains(.command) {
            if event.charactersIgnoringModifiers == "=" || event.charactersIgnoringModifiers == "+" { model.bigger(); return true }
            if event.charactersIgnoringModifiers == "-" { model.smaller(); return true }
        }
        return false
    }
}

/// A full-screen, click-through layer that draws only the black shape growing out of the pill.
final class MorphWindow: NSWindow {
    private let shape = CALayer()
    init(frame: NSRect) {
        super.init(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        // Just under the pill, so the card comes out of it and slips back under it.
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue - 1)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = false
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let view = NSView(frame: NSRect(origin: .zero, size: frame.size))
        view.wantsLayer = true
        shape.backgroundColor = NSColor(white: 0, alpha: 0.94).cgColor
        shape.cornerCurve = .continuous
        shape.shadowColor = NSColor.black.cgColor
        shape.shadowOpacity = 0.35
        shape.shadowRadius = 18
        shape.shadowOffset = CGSize(width: 0, height: -6)
        view.layer?.addSublayer(shape)
        contentView = view
    }
    /// What the card looks like at the big end of the move.
    var card = NSColor(white: 0, alpha: 0.94).cgColor
    /// A see-through card: the shape shows a glass edge and no drop shadow.
    var seeThrough = false

    func animate(from: NSRect, to: NSRect, opening: Bool, done: @escaping () -> Void) {
        let fromRadius = min(from.width, from.height) / 2, toRadius = min(20, min(to.width, to.height) / 2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shape.frame = to
        shape.cornerRadius = toRadius
        CATransaction.commit()
        // The card takes over once the shape is nearly there; the spring's tail plays underneath.
        DispatchQueue.main.asyncAfter(deadline: .now() + (opening ? 0.38 : 0.42), execute: done)
        CATransaction.begin()
        func spring(_ key: String, _ a: Any, _ b: Any) {
            let s = CASpringAnimation(keyPath: key)
            s.fromValue = a; s.toValue = b
            // A little overshoot opening, like the Dynamic Island; none closing.
            s.mass = 1; s.stiffness = opening ? 170 : 260; s.damping = opening ? 19 : 30
            s.duration = s.settlingDuration
            shape.add(s, forKey: key)
        }
        spring("position", NSValue(point: NSPoint(x: from.midX, y: from.midY)), NSValue(point: NSPoint(x: to.midX, y: to.midY)))
        spring("bounds.size", NSValue(size: from.size), NSValue(size: to.size))
        spring("cornerRadius", fromRadius, toRadius)
        // The pill's own grey at the pill end, the card's black at the other.
        let pill = NSColor(white: 0.16, alpha: 0.95).cgColor
        let shadowTo: Float = seeThrough ? 0 : 0.35
        if seeThrough {
            // The glass edge grows out of the pill along with it.
            shape.borderColor = NSColor(white: 1, alpha: 0.3).cgColor
            let edge = CABasicAnimation(keyPath: "borderWidth")
            edge.fromValue = opening ? 0 : 1; edge.toValue = opening ? 1 : 0; edge.duration = 0.25
            shape.borderWidth = opening ? 1 : 0
            shape.add(edge, forKey: "edge")
        }
        let tint = CABasicAnimation(keyPath: "backgroundColor")
        tint.fromValue = opening ? pill : card; tint.toValue = opening ? card : pill
        tint.duration = opening ? 0.25 : 0.3
        shape.backgroundColor = opening ? card : pill
        shape.add(tint, forKey: "tint")
        let shadow = CABasicAnimation(keyPath: "shadowOpacity")
        shadow.fromValue = opening ? 0 : shadowTo; shadow.toValue = opening ? shadowTo : 0; shadow.duration = 0.3
        shape.shadowOpacity = opening ? shadowTo : 0
        shape.add(shadow, forKey: "shadow")
        if !opening {
            // It melts into the pill: gone just as it reaches it.
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1; fade.toValue = 0; fade.beginTime = CACurrentMediaTime() + 0.26; fade.duration = 0.12
            fade.fillMode = .forwards; fade.isRemovedOnCompletion = false
            shape.add(fade, forKey: "fade")
        }
        CATransaction.commit()
    }
}

/// The display link's target: holds the window weakly so the link never keeps it alive.
@MainActor
private final class FollowTarget: NSObject {
    weak var window: PrompterWindow?
    init(_ window: PrompterWindow) { self.window = window }
    @objc func tick(_ link: CADisplayLink) { window?.followTick(link) }
}

/// Never takes the keyboard: whatever app you're in keeps it, so dictation (and your typing)
/// always lands there, never in the prompter.
final class PrompterPanel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    override func keyDown(with event: NSEvent) { if !onKey(event) { super.keyDown(with: event) } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey(event) || super.performKeyEquivalent(with: event) }
}

// MARK: - The card

struct PrompterView: View {
    @ObservedObject var model: TeleprompterModel

    var body: some View {
        ZStack {
            PrompterBackground(model: model)
            PrompterText(model: model)
                .padding(.horizontal, 26)
                .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                             .init(color: .black, location: 0.86), .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
            if model.follower.finished {
                Text("End of script")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.primary.opacity(0.5))
                    .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 20)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack(alignment: .bottom) {
                // A dark band so the dock reads clearly over the text.
                if model.controlsShown {
                    LinearGradient(colors: [model.cardColor.color.opacity(0), model.cardColor.color.opacity(model.solidBackground ? 0.92 : 0.22), model.cardColor.color.opacity(model.solidBackground ? 1 : 0.32)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 64).allowsHitTesting(false).transition(.opacity)
                }
                PrompterDock(model: model).padding(.horizontal, 12).padding(.bottom, 10)
            }
            .animation(.easeOut(duration: 0.2), value: model.controlsShown)
        }
        .overlay(alignment: .top) {
            if let problem = model.problem {
                Text(problem)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color(white: 0.18)))
                    .padding(.top, 12).padding(.horizontal, 40)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onHover { model.hovering = $0 }
        .environment(\.colorScheme, model.cardColor.isLight ? .light : .dark)
    }
}

/// The card behind the text: solid colour, or see-through glass tinted with it. Opacity sets how
/// much of the colour shows (solid) or how strong the tint is over the blur (glass).
private struct PrompterBackground: View {
    @ObservedObject var model: TeleprompterModel
    var body: some View {
        ZStack {
            if model.solidBackground {
                model.cardColor.color.opacity(model.backgroundOpacity)
            } else {
                // See-through glass: no blur at all, whatever is behind shows clearly. Only a
                // light wash of the card colour (opacity × 0.3, so 45% ≈ a 13% wash), a soft top
                // sheen and a thin bright edge, like a pane of glass.
                model.cardColor.color.opacity(model.backgroundOpacity * 0.3)
                LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0)], startPoint: .top, endPoint: .center)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.35), Color.white.opacity(0.10)],
                                                 startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
        }
    }
}


/// The dock along the card's bottom: microphone (level and name), then close, hide, full screen,
/// edit, restart and listen, and the status on the right. The eye folds everything into itself
/// and slides to the corner; pressed again, the buttons spring back out of it.
private struct PrompterDock: View {
    @ObservedObject var model: TeleprompterModel
    @Namespace private var space
    private let spring = Animation.spring(response: 0.42, dampingFraction: 0.8)

    var body: some View {
        HStack(spacing: 8) {
            if model.controlsShown {
                MicLevel(level: model.level, active: model.listening)
                    .transition(fold(0))
                Text(model.micName)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(.primary.opacity(0.7))
                    .lineLimit(1).truncationMode(.tail).frame(maxWidth: 110, alignment: .leading)
                    .transition(fold(0))
                HStack(spacing: 6) {
                    dot("xmark", "Close teleprompter", index: 0) { model.close() }
                    eye
                    dot(model.isBig ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", model.isBig ? "Exit full screen" : "Full screen", index: 1) { model.toggleFullScreen() }
                    dot("square.and.pencil", "Edit script", index: 2) { model.edit() }
                    dot("arrow.counterclockwise", "Restart", index: 3) { model.restart() }
                    dot(model.running ? "mic.fill" : "mic.slash.fill", model.running ? "Pause" : "Listen", tint: model.running ? Color(red: 0.2, green: 0.47, blue: 0.96) : nil, index: 4) { model.togglePlay() }
                }
                Spacer(minLength: 8)
                Text(status).font(.system(size: 11, weight: .medium)).foregroundStyle(.primary.opacity(0.6))
                    .transition(fold(5))
            } else {
                Spacer()
                eye
            }
        }
        .frame(height: 28)
        .animation(spring, value: model.controlsShown)
    }

    private var status: String {
        if model.pausedForDictation { return "dictating…" }
        if !model.running { return model.follower.finished ? "finished" : "paused" }
        return model.followVoice ? (model.listening ? "listening" : "starting…") : "steady"
    }

    private var eye: some View {
        Button { withAnimation(spring) { model.controlsShown.toggle() } } label: {
            Image(systemName: "eye")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.primary.opacity(model.controlsShown ? 0.22 : 0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .matchedGeometryEffect(id: "eye", in: space)
        .help(model.controlsShown ? "Hide controls" : "Show controls")
        .accessibilityLabel(model.controlsShown ? "Hide controls" : "Show controls")
    }

    /// Each button shrinks into the eye (and grows back out), one just after another.
    private func fold(_ index: Int) -> AnyTransition {
        .asymmetric(insertion: .scale(scale: 0.2, anchor: .trailing).combined(with: .opacity)
                        .animation(spring.delay(Double(index) * 0.025)),
                    removal: .scale(scale: 0.2, anchor: .trailing).combined(with: .opacity)
                        .animation(.easeIn(duration: 0.16)))
    }

    private func dot(_ symbol: String, _ label: String, tint: Color? = nil, index: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .bold)).foregroundStyle(.primary)
                .frame(width: 26, height: 26)
                .background(Circle().fill(tint ?? Color.primary.opacity(0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain).help(label).accessibilityLabel(label)
        .transition(fold(index))
    }
}

/// Four little bars that rise with your voice.
private struct MicLevel: View {
    let level: Double
    let active: Bool
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<4, id: \.self) { i in
                let lit = active && level > Double(i) * 0.22
                Capsule().fill(Color.primary.opacity(lit ? 0.9 : 0.3))
                    .frame(width: 2.5, height: lit ? 7 + 7 * min(1, level) * Double(4 - abs(i - 2)) / 4 : 7)
            }
        }
        .frame(width: 18, height: 16)
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}

extension View {
    /// Liquid Glass on macOS 26, a blurred material before it.
    @ViewBuilder func glassCapsule() -> some View {
        if #available(macOS 26.0, *) { self.glassEffect(.regular.interactive(), in: Capsule()) }
        else { self.background(.ultraThinMaterial, in: Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1)) }
    }
    @ViewBuilder func glassCircle() -> some View {
        if #available(macOS 26.0, *) { self.glassEffect(.regular.interactive(), in: Circle()) }
        else { self.background(.ultraThinMaterial, in: Circle()).overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 1)) }
    }
}

// MARK: - The text

/// The script as one flowing paragraph. Words already said are grey (history, above the middle),
/// the rest white; the line you're on sits at the middle. Click a word to continue from it;
/// scroll by hand and rest a moment to continue from the middle line.
private struct PrompterText: NSViewRepresentable {
    @ObservedObject var model: TeleprompterModel

    func makeNSView(context: Context) -> PrompterScrollView {
        let view = PrompterScrollView()
        view.onPick = { index in MainActor.assumeIsolated { model.jump(to: index) } }
        return view
    }
    func updateNSView(_ view: PrompterScrollView, context: Context) {
        view.update(words: model.follower.words, current: model.follower.current, size: model.fontSize,
                    ink: model.cardColor.isLight && model.solidBackground ? .black : .white)
        view.setSeeThrough(!model.solidBackground)
    }
}

/// The text and its motion, done the way the smoothest prompters do it:
/// - A display-link-driven, critically damped spring moves the view. New voice updates only move
///   its target, so the motion keeps its momentum instead of restarting (no stop-start jerks).
/// - The target glides word by word: across a line it creeps toward the next line in proportion
///   to how far along the line you are, so the text moves continuously rather than a line at a time.
/// - Positions are rounded to whole device pixels, so text doesn't shimmer as it moves.
/// - Words fade from white to grey as they're said, one after another (a short sweep when several
///   are recognised at once), using temporary colours that don't re-lay out the text.
final class PrompterScrollView: NSView {
    var onPick: (Int) -> Void = { _ in }
    private let scroll = NSScrollView()
    private let text = PrompterTextView()
    private var ranges: [NSRange] = []
    private var shownWords: [ScriptFollower.Word] = []
    private var shownSize: CGFloat = 0
    private var shownCurrent = -1
    /// The text colour: white on dark cards, black on white ones.
    private var ink: NSColor = .white
    private var settle: DispatchWorkItem?
    private var userScrolling = false

    // Spring state, in the clip view's coordinates (y down).
    private var y: CGFloat = 0
    private var velocity: CGFloat = 0
    private var target: CGFloat = 0
    private var lastFrame: CFTimeInterval = 0
    private var link: CADisplayLink?
    /// About half a second to settle, never overshooting.
    private let omega: CGFloat = 2 * .pi / 0.62

    // Per word: how "read" it looks (0 white … 1 grey), where it's heading, and when to start.
    private var shade: [Double] = []
    private var goal: [Double] = []
    private var startAt: [CFTimeInterval] = []
    private var fading = Set<Int>()
    /// Each word's line (middle y) and the next line's, for the word-by-word glide.
    private var lineMid: [CGFloat] = []
    private var lineNext: [CGFloat] = []
    private var lineFraction: [CGFloat] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autoresizingMask = [.width, .height]
        scroll.frame = bounds
        text.isEditable = false
        text.isSelectable = false
        text.drawsBackground = false
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.textContainer?.lineFragmentPadding = 0
        text.autoresizingMask = [.width]
        text.onClick = { [weak self] point in self?.pick(at: point) }
        text.wantsLayer = true
        scroll.documentView = text
        addSubview(scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        NotificationCenter.default.addObserver(self, selector: #selector(scrolledEnd), name: NSScrollView.didEndLiveScrollNotification, object: scroll)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { link?.invalidate(); link = nil }
    }

    override func layout() {
        super.layout()
        // Half a card of room above and below, so the first and last lines can reach the middle.
        let inset = max(0, bounds.height / 2 - shownSize * 0.7)
        if text.textContainerInset.height != inset { text.textContainerInset = NSSize(width: 0, height: inset); text.sizeToFit() }
        measureLines()
        retarget(jump: true)
    }

    /// On a see-through card the words get a soft shadow, so they read over any background.
    func setSeeThrough(_ on: Bool) {
        guard (text.shadow != nil) != on else { return }
        if on {
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.55)
            shadow.shadowBlurRadius = 6
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            text.shadow = shadow
        } else {
            text.shadow = nil
        }
    }

    func update(words: [ScriptFollower.Word], current: Int, size: Double, ink: NSColor = .white) {
        if ink != self.ink { self.ink = ink; paintAll() }
        let size = CGFloat(size)
        if words != shownWords || size != shownSize {
            let fresh = words != shownWords
            shownWords = words; shownSize = size
            let string = NSMutableAttributedString()
            ranges = []
            for (i, word) in words.enumerated() {
                if i > 0 { string.append(NSAttributedString(string: " ")) }
                ranges.append(NSRange(location: string.length, length: (word.text as NSString).length))
                string.append(NSAttributedString(string: word.text))
            }
            let paragraph = NSMutableParagraphStyle(); paragraph.lineHeightMultiple = 1.12
            string.addAttributes([.font: NSFont.systemFont(ofSize: size, weight: .medium), .paragraphStyle: paragraph,
                                  .foregroundColor: ink], range: NSRange(location: 0, length: string.length))
            for (i, word) in words.enumerated() where word.note {
                string.addAttribute(.font, value: NSFontManager.shared.convert(NSFont.systemFont(ofSize: size * 0.8, weight: .regular), toHaveTrait: .italicFontMask), range: ranges[i])
            }
            text.textStorage?.setAttributedString(string)
            if fresh {
                shade = words.indices.map { $0 < current ? 1 : 0 }
                goal = shade
                startAt = Array(repeating: 0, count: words.count)
                fading = []
                shownCurrent = current
            }
            needsLayout = true
            layoutSubtreeIfNeeded()
            paintAll()
            retarget(jump: fresh)
            if !fresh { advance(to: current) }
            return
        }
        advance(to: current)
    }

    /// The reading position moved: words between fade one after another, then the spring follows.
    private func advance(to current: Int) {
        guard current != shownCurrent else { return }
        let now = CACurrentMediaTime()
        let from = max(0, shownCurrent), forward = current > from
        let span = forward ? from..<min(current, shade.count) : min(current, shade.count)..<min(from, shade.count)
        // A burst of recognised words sweeps across over at most ~0.35 s.
        let step = forward ? min(0.06, 0.35 / Double(max(1, span.count))) : 0
        for (n, i) in span.enumerated() {
            goal[i] = forward ? 1 : 0
            startAt[i] = now + Double(n) * step
            fading.insert(i)
        }
        let previous = shownCurrent
        shownCurrent = current
        if previous >= 0 && previous < ranges.count { paint(previous) }
        if current < ranges.count { paint(current) }
        if !userScrolling { retarget(jump: false) }
        run()
    }

    // MARK: Colour

    private func color(_ i: Int) -> NSColor {
        let word = shownWords[i]
        if word.note { return ink.withAlphaComponent(0.3) }
        if i == shownCurrent { return ink }
        return ink.withAlphaComponent(0.9 - 0.5 * shade[i])
    }
    private func paint(_ i: Int) {
        text.layoutManager?.addTemporaryAttribute(.foregroundColor, value: color(i), forCharacterRange: ranges[i])
    }
    private func paintAll() { for i in ranges.indices where i < shade.count { paint(i) } }

    // MARK: Where to be

    private func measureLines() {
        guard let manager = text.layoutManager, let container = text.textContainer, !ranges.isEmpty else { lineMid = []; return }
        manager.ensureLayout(for: container)
        let inset = text.textContainerInset.height
        lineMid = ranges.map { range in
            let glyph = manager.glyphIndexForCharacter(at: range.location)
            return manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).midY + inset
        }
        // For each word: its place along its line, and where the next line sits.
        lineNext = Array(repeating: 0, count: lineMid.count)
        lineFraction = Array(repeating: 0, count: lineMid.count)
        var start = 0
        while start < lineMid.count {
            var end = start
            while end + 1 < lineMid.count && abs(lineMid[end + 1] - lineMid[start]) < 1 { end += 1 }
            let next = end + 1 < lineMid.count ? lineMid[end + 1] : lineMid[start] + shownSize * 1.3
            for i in start...end {
                lineNext[i] = next
                lineFraction[i] = CGFloat(i - start) / CGFloat(end - start + 1)
            }
            start = end + 1
        }
    }

    private func retarget(jump: Bool) {
        guard !lineMid.isEmpty else { return }
        let i = min(max(0, shownCurrent), lineMid.count - 1)
        let focus = lineMid[i] + (lineNext[i] - lineMid[i]) * lineFraction[i] * 0.85
        target = max(0, focus - scroll.contentView.bounds.height / 2)
        if jump { y = target; velocity = 0; place() } else { run() }
    }

    // MARK: Motion

    private func run() {
        guard link == nil, window != nil else { return }
        lastFrame = 0
        let link = displayLink(target: self, selector: #selector(frame(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func frame(_ link: CADisplayLink) {
        let now = link.timestamp
        let dt = lastFrame == 0 ? 1.0 / 60 : min(1.0 / 20, now - lastFrame)
        lastFrame = now
        if !userScrolling {
            // Critically damped spring, in a few small steps for stability.
            let steps = 4, h = CGFloat(dt) / CGFloat(steps)
            for _ in 0..<steps {
                let accel = -omega * omega * (y - target) - 2 * omega * velocity
                velocity += accel * h
                y += velocity * h
            }
            place()
        }
        // Word fades: about a third of a second each.
        for i in fading {
            guard now >= startAt[i] else { continue }
            let delta = dt / 0.32
            shade[i] = goal[i] > shade[i] ? min(goal[i], shade[i] + delta) : max(goal[i], shade[i] - delta)
            paint(i)
            if shade[i] == goal[i] { fading.remove(i) }
        }
        let still = userScrolling || (abs(y - target) < 0.3 && abs(velocity) < 0.3)
        if still && fading.isEmpty {
            if !userScrolling { y = target; place() }
            self.link?.invalidate(); self.link = nil
        }
    }

    /// Moves the text, snapped to whole device pixels so it stays crisp in motion.
    private func place() {
        let scale = window?.backingScaleFactor ?? 2
        let snapped = (y * scale).rounded() / scale
        if scroll.contentView.bounds.origin.y != snapped {
            scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: snapped))
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    // MARK: Picking a place

    private func pick(at point: NSPoint) {
        let local = NSPoint(x: point.x - text.textContainerInset.width, y: point.y - text.textContainerInset.height)
        guard let manager = text.layoutManager, let container = text.textContainer else { return }
        let char = manager.characterIndex(for: local, in: container, fractionOfDistanceBetweenInsertionPoints: nil)
        if let word = ranges.lastIndex(where: { $0.location <= char }) { onPick(word) }
    }

    @objc private func scrolled() { userScrolling = true; settle?.cancel() }
    @objc private func scrolledEnd() {
        settle?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Continue from whatever sits at the middle line now; the spring starts from here.
            self.y = self.scroll.contentView.bounds.origin.y
            self.velocity = 0
            self.userScrolling = false
            self.pick(at: NSPoint(x: self.text.bounds.midX, y: self.scroll.contentView.bounds.midY))
        }
        settle = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }
}

private final class PrompterTextView: NSTextView {
    var onClick: (NSPoint) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) {
        // A drag moves the card; a click picks a word.
        let start = event.locationInWindow
        guard let window, let next = window.nextEvent(matching: [.leftMouseUp, .leftMouseDragged]) else { return }
        if next.type == .leftMouseUp, hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) < 4 {
            onClick(convert(start, from: nil))
        } else {
            window.performDrag(with: event)
        }
    }
    override var acceptsFirstResponder: Bool { false }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
