import AppKit
import SwiftUI

/// Handle corner drags before AppKit's background-window drag recognizer.
final class FlowDeskWindow: NSWindow {
    private var resizeStart: (frame:NSRect, mouse:NSPoint)?
    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown {
            let point = event.locationInWindow
            if point.x >= frame.width - 28 && point.y <= 28 && point.y >= 0 {
                resizeStart = (frame, convertPoint(toScreen:point))
                return
            }
        }
        if let start = resizeStart {
            if event.type == .leftMouseDragged {
                let mouse = convertPoint(toScreen:event.locationInWindow), ratio:CGFloat = 8.0/11.0
                let dx = mouse.x - start.mouse.x, dy = start.mouse.y - mouse.y
                let delta = abs(dx) >= abs(dy * ratio) ? dx : dy * ratio
                let visible = (screen ?? NSScreen.main)?.visibleFrame ?? start.frame
                let limit = max(minSize.width, min(visible.maxX - start.frame.minX,(start.frame.maxY - visible.minY) * ratio))
                let width = min(limit,max(minSize.width,start.frame.width+delta)), height = width/ratio
                setFrame(NSRect(x:start.frame.minX,y:start.frame.maxY-height,width:width,height:height),display:true)
                return
            }
            if event.type == .leftMouseUp { resizeStart = nil; return }
        }
        super.sendEvent(event)
    }
}

/// A live scroll position for the portrait window's six-dot scrubber.
final class HistoryScrollPosition: ObservableObject {
    @Published private(set) var fraction: CGFloat = 0
    private weak var scroll: NSScrollView?
    private var observers: [NSObjectProtocol] = []
    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func suppressNativeScrollers(_ view: NSScrollView) {
        if view.hasVerticalScroller { view.hasVerticalScroller = false }
        if view.hasHorizontalScroller { view.hasHorizontalScroller = false }
        view.verticalScroller?.isHidden = true
        view.horizontalScroller?.isHidden = true
    }

    func connect(_ view: NSScrollView) {
        guard scroll !== view else { refresh(); return }
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeAll(); scroll = view
        let center = NotificationCenter.default
        view.contentView.postsBoundsChangedNotifications = true
        view.contentView.postsFrameChangedNotifications = true
        observers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: view.contentView, queue: .main) { [weak self] _ in self?.refresh() })
        observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: view.contentView, queue: .main) { [weak self] _ in self?.refresh() })
        if let document = view.documentView {
            document.postsFrameChangedNotifications = true
            observers.append(center.addObserver(forName: NSView.frameDidChangeNotification, object: document, queue: .main) { [weak self] _ in self?.refresh() })
        }
        observers.append(center.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.refresh() })
        refresh()
    }
    private func refresh() {
        guard let scroll else { return }
        suppressNativeScrollers(scroll)
        guard let document=scroll.documentView else{return}
        let visible = scroll.documentVisibleRect
        let range = max(0, document.bounds.height - visible.height)
        let offset = document.isFlipped ? visible.minY - document.bounds.minY : document.bounds.maxY - visible.maxY
        let value = range > 0 ? min(1, max(0, offset / range)) : 0
        if abs(fraction - value) > 0.001 { fraction = value }
    }
    func seek(_ fraction: CGFloat) {
        guard let scroll, let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let range = max(0, document.bounds.height - clip.bounds.height)
        let value = min(1, max(0, fraction))
        let y = document.frame.minY + (document.isFlipped ? value : 1 - value) * range
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        scroll.reflectScrolledClipView(clip); refresh()
    }
}

struct ScrollPositionProbe: NSViewRepresentable {
    let position: HistoryScrollPosition
    final class Probe: NSView {
        weak var position: HistoryScrollPosition?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); attach() }
        override func viewDidMoveToSuperview() { super.viewDidMoveToSuperview(); attach() }
        func attach() { DispatchQueue.main.async { [weak self] in
            guard let self, let scroll = self.enclosingScrollView else { return }
            self.position?.connect(scroll)
        } }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
    func makeNSView(context: Context) -> Probe { let view = Probe(); view.position = position; return view }
    func updateNSView(_ nsView: Probe, context: Context) { nsView.position = position; nsView.attach() }
}

struct DottedScrollbar: View {
    @ObservedObject var position: HistoryScrollPosition
    private let count = 6
    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { index in
                Circle().fill(index == Int((position.fraction * CGFloat(count - 1)).rounded()) ? Color.primary : Color.primary.opacity(0.26))
                    .frame(width: 4.5, height: 4.5)
            }
        }
        .frame(width: 20, height: 54).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            position.seek(min(1, max(0, (value.location.y - 5) / 44)))
        })
        .accessibilityLabel("History scroll position")
        .accessibilityValue("\(Int(position.fraction * 100)) percent")
        .accessibilityAdjustableAction { direction in
            switch direction { case .increment: position.seek(position.fraction + 0.2); case .decrement: position.seek(position.fraction - 0.2); @unknown default: break }
        }
    }
}

/// Keeps the top-left corner fixed and follows the window's 8:11 ratio.
struct CornerResizeHandle: NSViewRepresentable {
    final class Grip: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.labelColor.setStroke()
            let path = NSBezierPath(); path.lineWidth = 1.65; path.lineCapStyle = .round
            path.move(to: NSPoint(x: bounds.width - 15, y: 3))
            path.curve(to: NSPoint(x: bounds.width - 3, y: 15), controlPoint1: NSPoint(x: bounds.width - 8, y: 4), controlPoint2: NSPoint(x: bounds.width - 4, y: 8))
            path.stroke()
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override var mouseDownCanMoveWindow: Bool { false }
    }
    func makeNSView(context: Context) -> Grip { let view = Grip(); view.setAccessibilityLabel("Resize window"); return view }
    func updateNSView(_ view: Grip, context: Context) { view.needsDisplay = true }
}
