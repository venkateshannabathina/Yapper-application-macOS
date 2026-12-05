import AppKit
import SwiftUI

/// The two privacy lists where someone may have to add Yapper by hand.
enum PrivacyList {
    case accessibility, inputMonitoring
    var title:String {self == .accessibility ? "Accessibility" : "Input Monitoring"}
    var settingsAnchor:String {self == .accessibility ? "Privacy_Accessibility" : "Privacy_ListenEvent"}
}

/// A small floating tile that sits beside System Settings while it shows Accessibility or
/// Input Monitoring. Dragging the tile drops Yapper.app into the list, exactly like dragging
/// the app from Finder, so nobody has to hunt for it behind the "+" button.
@MainActor final class PermissionDragHelper {
    static let shared=PermissionDragHelper()
    static let tileSize=NSSize(width:380,height:96)
    private var panel:NSPanel?
    private(set) var list:PrivacyList?
    private var placements:[DispatchWorkItem]=[]

    /// Opens System Settings at `list` and floats the drag tile next to its window.
    func open(_ list:PrivacyList) {
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?\(list.settingsAnchor)") {NSWorkspace.shared.open(url)}
        show(list)
    }

    func show(_ list:PrivacyList) {
        self.list=list
        let panel=self.panel ?? makePanel()
        self.panel=panel
        setContent(list,in:panel)
        place(panel)
        panel.orderFrontRegardless()
        // System Settings takes a moment to launch or switch panes: follow its window as it appears.
        placements.forEach {$0.cancel()}
        placements=[0.4,0.9,1.6,2.6].map { delay in
            let job=DispatchWorkItem {[weak self] in
                guard let self,let panel=self.panel,panel.isVisible else {return}
                self.place(panel)
            }
            DispatchQueue.main.asyncAfter(deadline:.now()+delay,execute:job)
            return job
        }
    }

    func close() {
        placements.forEach {$0.cancel()};placements=[]
        panel?.orderOut(nil);list=nil
    }

    private func makePanel()->NSPanel {
        let panel=TilePanel(contentRect:NSRect(origin:.zero,size:Self.tileSize),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=true
        panel.level = .floating                 // above System Settings
        panel.hidesOnDeactivate=false           // Yapper is in the background while Settings is open
        panel.isMovableByWindowBackground=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.isReleasedWhenClosed=false
        return panel
    }

    private func setContent(_ list:PrivacyList,in panel:NSPanel) {
        let frame=NSRect(origin:.zero,size:Self.tileSize)
        let host=NSHostingView(rootView:DragTile(list:list) {[weak self] in self?.close()})
        host.frame=frame;host.autoresizingMask=[.width,.height]
        if #available(macOS 26.0,*) {
            let glass=NSGlassEffectView(frame:frame)
            glass.cornerRadius=26
            glass.contentView=host
            panel.contentView=glass
        } else {
            let blur=NSVisualEffectView(frame:frame)
            blur.material = .popover;blur.blendingMode = .behindWindow;blur.state = .active
            blur.wantsLayer=true;blur.layer?.cornerRadius=22;blur.layer?.masksToBounds=true
            blur.addSubview(host)
            panel.contentView=blur
        }
    }

    /// Under System Settings, centred on its list column; beside it if there is no room below;
    /// inside its bottom edge as a last resort; the bottom of the screen if it isn't open yet.
    private func place(_ panel:NSPanel) {
        let size=panel.frame.size
        guard let settings=Self.settingsWindowFrame(),
              let screen=NSScreen.screens.first(where:{$0.frame.intersects(settings)}) ?? NSScreen.main else {
            if let v=NSScreen.main?.visibleFrame {panel.setFrameOrigin(NSPoint(x:v.midX-size.width/2,y:v.minY+40))}
            return
        }
        let visible=screen.visibleFrame
        var origin=NSPoint(x:settings.midX+settings.width*0.14-size.width/2,y:settings.minY-size.height-14)
        if origin.y<visible.minY {
            origin=NSPoint(x:settings.maxX+14,y:settings.midY-size.height/2)
            if origin.x+size.width>visible.maxX {origin=NSPoint(x:settings.maxX-size.width-24,y:settings.minY+24)}
        }
        origin.x=min(max(origin.x,visible.minX+8),visible.maxX-size.width-8)
        origin.y=min(max(origin.y,visible.minY+8),visible.maxY-size.height-8)
        panel.setFrameOrigin(origin)
    }

    /// System Settings' main window in AppKit screen coordinates. Window owner and bounds are
    /// readable without Screen Recording permission (window titles are not, and aren't used).
    private static func settingsWindowFrame()->NSRect? {
        guard let pid=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.systempreferences").first?.processIdentifier,
              let info=CGWindowListCopyWindowInfo([.optionOnScreenOnly,.excludeDesktopElements],kCGNullWindowID) as? [[String:Any]] else {return nil}
        let frames=info.filter {($0[kCGWindowOwnerPID as String] as? pid_t)==pid && ($0[kCGWindowLayer as String] as? Int)==0}
            .compactMap {($0[kCGWindowBounds as String] as? NSDictionary).flatMap {CGRect(dictionaryRepresentation:$0 as CFDictionary)}}
        guard let bounds=frames.max(by:{$0.width*$0.height < $1.width*$1.height}) else {return nil}
        // CoreGraphics measures from the top of the primary display, AppKit from its bottom.
        let primaryHeight=NSScreen.screens.first?.frame.height ?? 0
        return NSRect(x:bounds.minX,y:primaryHeight-bounds.maxY,width:bounds.width,height:bounds.height)
    }
}

/// Borderless panels can't take clicks on their controls unless they may become key; this one
/// may, without activating Yapper.
private final class TilePanel:NSPanel {
    override var canBecomeKey:Bool {true}
}

private struct DragTile:View {
    let list:PrivacyList
    let close:()->Void
    @State private var bob=false
    var body:some View {
        HStack(alignment:.top,spacing:0) {
            HStack(spacing:14) {
                Image(nsImage:NSWorkspace.shared.icon(forFile:Bundle.main.bundlePath))
                    .resizable().frame(width:56,height:56)
                    .offset(y:bob ? -3:2)   // a gentle bob that says "pick me up"
                    .animation(.easeInOut(duration:0.9).repeatForever(autoreverses:true),value:bob)
                VStack(alignment:.leading,spacing:3) {
                    Text("Drag Yapper into the list").font(.system(size:13,weight:.semibold))
                    Text("Drop it on \(list.title) in System Settings, then switch Yapper on.")
                        .font(.system(size:11)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                }
                Spacer(minLength:0)
            }
            .padding(.leading,18).frame(maxHeight:.infinity)
            .overlay(AppDragSource())   // the whole icon-and-text area picks up Yapper.app
            Button(action:close) {
                Image(systemName:"xmark.circle.fill").font(.system(size:15)).foregroundStyle(.secondary)
            }.buttonStyle(.plain).padding(10).help("Close").accessibilityLabel("Close")
        }
        .frame(width:PermissionDragHelper.tileSize.width,height:PermissionDragHelper.tileSize.height)
        .onAppear {bob=true}
        .accessibilityElement(children:.contain)
        .accessibilityLabel("Drag Yapper into the \(list.title) list in System Settings")
    }
}

/// Starts a Finder-style drag of Yapper.app (a file URL), which System Settings' privacy
/// lists accept just like a drag from the Applications folder.
private struct AppDragSource:NSViewRepresentable {
    final class SourceView:NSView,NSDraggingSource {
        private var started=false
        override var mouseDownCanMoveWindow:Bool {false}   // drag the app, not the tile
        override func acceptsFirstMouse(for event:NSEvent?)->Bool {true}
        override func resetCursorRects() {addCursorRect(bounds,cursor:.openHand)}
        override func mouseDown(with event:NSEvent) {started=false}
        override func mouseDragged(with event:NSEvent) {
            guard !started else {return}
            started=true
            let item=NSDraggingItem(pasteboardWriter:Bundle.main.bundleURL as NSURL)
            let point=convert(event.locationInWindow,from:nil)
            item.setDraggingFrame(NSRect(x:point.x-32,y:point.y-32,width:64,height:64),
                                  contents:NSWorkspace.shared.icon(forFile:Bundle.main.bundlePath))
            beginDraggingSession(with:[item],event:event,source:self)
        }
        func draggingSession(_ session:NSDraggingSession,sourceOperationMaskFor context:NSDraggingContext)->NSDragOperation {
            context == .outsideApplication ? [.copy,.link,.generic] : []
        }
    }
    func makeNSView(context:Context)->SourceView {SourceView()}
    func updateNSView(_ view:SourceView,context:Context) {}
}
