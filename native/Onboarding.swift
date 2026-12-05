import AppKit
import SwiftUI
import AVFoundation
import Speech

private let onboardingBlue = Color(red:109.0/255,green:145.0/255,blue:203.0/255)
private let onboardingInk = Color(red:0.09,green:0.12,blue:0.19)
/// The pale sky-white the welcome video fades into at the bottom.
private let onboardingMist = Color(red:0.955,green:0.972,blue:0.992)

/// Looping, silent sky video behind the welcome art. The bundled clip has no
/// audio track, so it never competes with the earbuds' Play/Pause gesture.
private struct OnboardingSky:NSViewRepresentable {
    final class PlayerView:NSView {
        private let player=AVQueuePlayer()
        private let playerLayer=AVPlayerLayer()
        private var looper:AVPlayerLooper?
        override init(frame:NSRect) {
            super.init(frame:frame)
            playerLayer.player=player
            playerLayer.videoGravity = .resizeAspectFill
            // Sky blue until the first frame arrives.
            playerLayer.backgroundColor=NSColor(red:0.33,green:0.58,blue:0.88,alpha:1).cgColor
            wantsLayer=true
            player.isMuted=true
            player.preventsDisplaySleepDuringVideoPlayback=false
            if let url=Bundle.main.url(forResource:"OnboardingSky",withExtension:"mp4") {
                looper=AVPlayerLooper(player:player,templateItem:AVPlayerItem(url:url))
            }
        }
        required init?(coder:NSCoder) {nil}
        override func makeBackingLayer()->CALayer {playerLayer}
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {player.pause()} else {player.play()}
        }
    }
    func makeNSView(context:Context)->PlayerView {PlayerView()}
    func updateNSView(_ view:PlayerView,context:Context) {}
}

/// Light-blue glass pill: soft vertical gradient, bright rim and a top highlight.
private struct GlassPillButtonStyle:ButtonStyle {
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .font(.system(size:15,weight:.medium))
            .foregroundStyle(Color(red:0.11,green:0.15,blue:0.22))
            .padding(.horizontal,20).frame(height:42)
            .background {
                Capsule()
                    .fill(LinearGradient(colors:[Color(red:0.92,green:0.96,blue:1.0),Color(red:0.71,green:0.83,blue:0.96)],startPoint:.top,endPoint:.bottom))
                    .overlay(Capsule().strokeBorder(.white.opacity(0.95),lineWidth:1.5))
                    .overlay(Capsule().inset(by:2.5).stroke(LinearGradient(colors:[.white.opacity(0.9),.white.opacity(0)],startPoint:.top,endPoint:.center),lineWidth:1))
                    .shadow(color:Color(red:0.2,green:0.36,blue:0.58).opacity(0.22),radius:9,y:3)
            }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.97:1)
            .brightness(configuration.isPressed ? -0.04:0)
            .animation(.easeOut(duration:0.12),value:configuration.isPressed)
    }
}

private final class OnboardingPermissions:ObservableObject {
    @Published var microphone=false
    @Published var speech=false
    @Published var showHelp=false
    @Published var copiedPath=false
    func refresh(_ model:FlowModel) {
        let m=AVCaptureDevice.authorizationStatus(for:.audio) == .authorized
        let s=SFSpeechRecognizer.authorizationStatus() == .authorized
        if microphone != m {microphone=m};if speech != s {speech=s}
        model.refreshPermissions()
    }
}

struct OnboardingView:View {
    @ObservedObject var model:FlowModel
    @StateObject private var permissions=OnboardingPermissions()
    private var busy:Bool {model.recording || model.waiting}
    private var allGranted:Bool {permissions.microphone && permissions.speech && model.accessibility && model.inputMonitoring}
    private var grantedCount:Int {[permissions.microphone,permissions.speech,model.accessibility,model.inputMonitoring].filter{$0}.count}
    var body:some View {
        ZStack {
            onboardingBlue.ignoresSafeArea()
            if model.onboardingStep == .welcome { welcome }
            else {
                GeometryReader { geometry in
                    let compact=geometry.size.height<530
                    VStack(alignment:.leading,spacing:compact ? 12:20) {
                        progressHeader
                        permissionsPage(compact:compact)
                    }.padding(.horizontal,compact ? 24:34).padding(.top,8).padding(.bottom,compact ? 16:23)
                }
            }
        }
        .foregroundStyle(.white)
        .animation(.easeInOut(duration:0.2),value:model.onboardingStep)
        .onAppear {permissions.refresh(model)}
        .onChange(of:model.onboardingStep) {_,_ in permissions.refresh(model)}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) {_ in permissions.refresh(model)}
        .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()) {_ in
            if model.onboardingStep == .permissions {permissions.refresh(model)}
        }
        .sheet(isPresented:$permissions.showHelp) {permissionHelp}
    }

    // Welcome: a looping sky video with the art and lettering laid over it, a soft
    // bottom edge (blur + fade, like the system's soft scroll edge) and the sign-in
    // button in the bottom-right corner. Only the button is interactive.
    private var welcome:some View {
        GeometryReader { g in
            let w=g.size.width,h=g.size.height
            // The art group keeps the supplied composition, laid out in a 375×359 unit box.
            let unit=min(h*0.70/359,w*0.90/375)
            let left=(w-375*unit)/2-w*0.02,top=h*0.04
            ZStack(alignment:.topLeading) {
                OnboardingSky()
                softEdge(height:h*0.32).frame(maxHeight:.infinity,alignment:.bottom)
                if let art=asset("OnboardingArt","png") {
                    Image(nsImage:art).resizable().frame(width:300*unit,height:321*unit)
                        .position(x:left+150*unit,y:top+160.5*unit)
                        .accessibilityHidden(true)
                }
                if let wordmark=asset("OnboardingWordmark","svg") {
                    Image(nsImage:wordmark).resizable().frame(width:280*unit,height:82*unit)
                        .position(x:left+(95+140)*unit,y:top+(277+41)*unit)
                        .accessibilityLabel("Yapper")
                } else {
                    Text("Yapper").font(.system(size:66*unit,weight:.heavy)).position(x:left+235*unit,y:top+318*unit)
                }
            }
            .overlay(alignment:.bottomTrailing) {
                Button {model.moveOnboarding(to:.permissions)} label: {
                    HStack(spacing:8) {
                        Image(systemName:"globe").font(.system(size:14,weight:.semibold))
                        Text("login via browser")
                    }
                }.buttonStyle(GlassPillButtonStyle()).padding(.trailing,28).padding(.bottom,26)
            }
            .frame(width:w,height:h).clipped()
        }.ignoresSafeArea()
    }
    /// Progressive blur that thickens toward the bottom, under a fade to the page colour.
    private func softEdge(height:CGFloat)->some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
                .mask(LinearGradient(stops:[.init(color:.clear,location:0),.init(color:.black,location:0.6)],startPoint:.top,endPoint:.bottom))
            LinearGradient(stops:[
                .init(color:onboardingMist.opacity(0),location:0),
                .init(color:onboardingMist.opacity(0.3),location:0.4),
                .init(color:onboardingMist.opacity(0.82),location:0.75),
                .init(color:onboardingMist,location:1)],startPoint:.top,endPoint:.bottom)
        }.frame(height:height).allowsHitTesting(false).accessibilityHidden(true)
    }
    private func asset(_ name:String,_ ext:String)->NSImage? {
        Bundle.main.url(forResource:name,withExtension:ext).flatMap {NSImage(contentsOf:$0)}
    }
    private var progressHeader:some View {
        HStack {
            Button {
                model.moveOnboarding(to:.welcome)
            } label: { Image(systemName:"chevron.left").font(.system(size:15,weight:.semibold)).frame(width:32,height:32).background(.white.opacity(0.16),in:Circle()) }
                .buttonStyle(.plain).disabled(busy).accessibilityLabel("Back")
            Spacer()
            HStack(spacing:6) {
                ForEach(0..<2,id:\.self) { i in Capsule().fill(.white.opacity(i == 1 ? 1:0.35)).frame(width:i == 1 ? 19:6,height:6) }
            }.accessibilityLabel("Step 2 of 2")
            Spacer()
            Color.clear.frame(width:32,height:32)
        }
    }
    private func title(_ eyebrow:String,_ heading:String,_ subtitle:String,compact:Bool)->some View {
        VStack(alignment:.leading,spacing:compact ? 6:9) {
            Text(eyebrow.uppercased()).font(.system(size:10,weight:.semibold)).tracking(1.6).foregroundStyle(.white.opacity(0.78))
            Text(heading).font(.system(size:compact ? 29:36,weight:.bold,design:.default)).tracking(-1.3).fixedSize(horizontal:false,vertical:true)
            Text(subtitle).font(.system(size:compact ? 12:14)).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func permissionsPage(compact:Bool)->some View {
        Group {
            title("Permissions","Let’s get you set up.","A few permissions let Yapper write wherever you speak.",compact:compact)
            VStack(spacing:0) {
                permissionRow("Microphone",detail:"Hear your voice",symbol:"mic",granted:permissions.microphone,compact:compact) {
                    if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for:.audio){_ in DispatchQueue.main.async{permissions.refresh(model)}}
                    } else {openPrivacy("Privacy_Microphone")}
                }
                divider
                permissionRow("Speech Recognition",detail:"Turn speech into text",symbol:"waveform",granted:permissions.speech,compact:compact) {
                    if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                        SFSpeechRecognizer.requestAuthorization{_ in DispatchQueue.main.async{permissions.refresh(model)}}
                    } else {openPrivacy("Privacy_SpeechRecognition")}
                }
                divider
                permissionRow("Accessibility",detail:"Insert at your cursor",symbol:"cursorarrow.rays",granted:model.accessibility,compact:compact) {model.requestAccessibility();openPrivacy("Privacy_Accessibility")}
                divider
                permissionRow("Input Monitoring",detail:"Use your global shortcut",symbol:"keyboard",granted:model.inputMonitoring,compact:compact) {model.requestInputMonitoring();openPrivacy("Privacy_ListenEvent")}
            }.padding(.horizontal,compact ? 12:16).background(.white,in:RoundedRectangle(cornerRadius:18))
            Spacer(minLength:0)
            VStack(spacing:10) {
                HStack(spacing:5){
                    Image(systemName:allGranted ? "checkmark.circle.fill":"lock.fill")
                    Text(allGranted ? "You’re all set." : "\(grantedCount) of 4 permissions granted")
                    if !model.accessibility || !model.inputMonitoring {
                        Spacer(minLength:3)
                        Button {permissions.copiedPath=false;permissions.showHelp=true} label: {Label("Need help?",systemImage:"questionmark.circle").font(.system(size:11,weight:.semibold))}
                            .buttonStyle(.plain).accessibilityLabel("Can’t find Yapper in System Settings?")
                    }
                }.font(.system(size:12,weight:.medium)).foregroundStyle(.white.opacity(0.94))
                primary("Continue",enabled:allGranted && !busy) {permissions.refresh(model);model.finishOnboarding()}
            }
        }
    }
    private var divider:some View {Rectangle().fill(onboardingInk.opacity(0.07)).frame(height:1)}
    private func permissionRow(_ name:String,detail:String,symbol:String,granted:Bool,compact:Bool,action:@escaping()->Void)->some View {
        HStack(spacing:11) {
            Image(systemName:symbol).font(.system(size:16,weight:.medium)).foregroundStyle(onboardingInk).frame(width:34,height:34).background(onboardingBlue.opacity(0.14),in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:3) {Text(name).font(.system(size:13,weight:.semibold));Text(detail).font(.system(size:11)).foregroundStyle(onboardingInk.opacity(0.6))}
            Spacer(minLength:6)
            if granted {Image(systemName:"checkmark.circle.fill").foregroundStyle(Color(red:0.18,green:0.57,blue:0.33)).font(.system(size:20)).accessibilityLabel("\(name) granted")}
            else {Button(action:action) {Text("Allow").font(.system(size:12,weight:.semibold)).foregroundStyle(onboardingInk).frame(width:59,height:29).background(onboardingBlue.opacity(0.16),in:Capsule())}.buttonStyle(.plain).accessibilityLabel("Allow \(name)")}
        }.foregroundStyle(onboardingInk).padding(.vertical,compact ? 7:12)
    }
    private func primary(_ label:String,enabled:Bool,action:@escaping()->Void)->some View {
        Button(action:action) {Text(label).font(.system(size:14,weight:.semibold)).foregroundStyle(onboardingInk).frame(maxWidth:.infinity).frame(height:42).background(.white.opacity(enabled ? 1:0.48),in:Capsule())}.buttonStyle(.plain).disabled(!enabled)
    }
    private var permissionHelp:some View {
        VStack(alignment:.leading,spacing:14) {
            HStack {
                Text("Can’t find Yapper?").font(.system(size:20,weight:.semibold))
                Spacer()
                Button {permissions.showHelp=false} label:{Image(systemName:"xmark.circle.fill").font(.system(size:18)).foregroundStyle(.secondary)}.buttonStyle(.plain).accessibilityLabel("Close help")
            }
            Text("macOS requires your approval for typing and global shortcuts. Add Yapper once in each permission list.").font(.system(size:12)).foregroundStyle(.secondary)
            VStack(alignment:.leading,spacing:10) {
                helpStep("1","Open System Settings → Privacy & Security. Choose Accessibility (Device Control and Data Access) or Input Monitoring.")
                helpStep("2","Click + if Yapper is not listed. Choose Yapper.app, then turn its switch on.")
                helpStep("3","Return to Yapper. If macOS requests a restart, quit and reopen the same app.")
            }.padding(12).background(Color(nsColor:NSColor(white:0.95,alpha:1)),in:RoundedRectangle(cornerRadius:12))
            HStack(spacing:8) {
                Button {NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])} label:{Label("Show in Finder",systemImage:"folder")}.buttonStyle(.borderedProminent)
                Button {NSPasteboard.general.clearContents();NSPasteboard.general.setString(Bundle.main.bundleURL.path,forType:.string);permissions.copiedPath=true} label:{Text(permissions.copiedPath ? "Copied!":"Copy app path")}.buttonStyle(.bordered)
            }.controlSize(.small)
            HStack {Button("Accessibility") {openPrivacy("Privacy_Accessibility")};Button("Input Monitoring") {openPrivacy("Privacy_ListenEvent")};Spacer()}.controlSize(.small)
        }.padding(22).frame(width:344).foregroundStyle(onboardingInk).background(.white)
    }
    private func helpStep(_ number:String,_ text:String)->some View {
        HStack(alignment:.top,spacing:8) {
            Text(number).font(.system(size:11,weight:.semibold)).frame(width:19,height:19).background(onboardingBlue.opacity(0.17),in:Circle())
            Text(text).font(.system(size:11)).fixedSize(horizontal:false,vertical:true)
        }
    }
    private func openPrivacy(_ pane:String) {if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?\(pane)"){NSWorkspace.shared.open(url)}}
}
