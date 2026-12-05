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

private extension View {
    /// The system's own pill button: Liquid Glass on macOS 26+, a bordered capsule before.
    @ViewBuilder func nativePill()->some View {
        if #available(macOS 26.0, *) {self.buttonStyle(.glass).buttonBorderShape(.capsule)}
        else {self.buttonStyle(.bordered).buttonBorderShape(.capsule)}
    }
}

private final class OnboardingHelp:ObservableObject {
    @Published var showHelp=false
    @Published var copiedPath=false
}

/// The sign-in page (`.signIn`) and the permissions page (`.setup`). Which one shows, and when
/// either closes, is up to AppFlow: these pages only report what the person did.
struct OnboardingView:View {
    @ObservedObject var model:FlowModel
    @StateObject private var permissions=OnboardingHelp()
    @ObservedObject private var account=Account.shared
    private var busy:Bool {model.recording || model.waiting}
    private var allGranted:Bool {model.permissionsReady}
    private var grantedCount:Int {4-model.missingPermissions.count}
    /// Opened again from the banner or menu after first-run setup, rather than as part of it.
    private var revisiting:Bool {model.flow.setupDone}
    var body:some View {
        ZStack {
            // One sky behind both pages, so the video keeps playing between steps.
            GeometryReader { g in
                ZStack(alignment:.bottom) {
                    OnboardingSky()
                    softEdge(height:g.size.height*0.38)
                }
            }.ignoresSafeArea()
            if model.screen == .signIn { welcome }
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
        .animation(.easeInOut(duration:0.2),value:model.screen)
        .onAppear {model.refreshPermissions()}
        .onChange(of:model.screen) {_,_ in model.refreshPermissions()}
        // The drag tile has done its job once its list includes Yapper.
        .onChange(of:model.accessibility) {_,granted in if granted && PermissionDragHelper.shared.list == .accessibility {PermissionDragHelper.shared.close()}}
        .onChange(of:model.inputMonitoring) {_,granted in if granted && PermissionDragHelper.shared.list == .inputMonitoring {PermissionDragHelper.shared.close()}}
        .onDisappear {PermissionDragHelper.shared.close()}
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) {_ in model.refreshPermissions()}
        .onReceive(Timer.publish(every:1,on:.main,in:.common).autoconnect()) {_ in
            if model.screen == .setup {model.refreshPermissions()}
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
            // Under the lettering, `below` points are kept for the sign-in button and terms.
            let below:CGFloat=136,top=h*0.03
            let unit=min((h-top-below)/359,w*0.90/375)
            let left=(w-375*unit)/2-w*0.02
            let wordmarkCenterX=left+235*unit,wordmarkBottom=top+359*unit
            ZStack(alignment:.topLeading) {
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
            .overlay(alignment:.top) {
                signIn.padding(.top,wordmarkBottom+14).offset(x:wordmarkCenterX-w/2)
            }
            .frame(width:w,height:h).clipped()
        }.ignoresSafeArea()
    }
    /// Centred under the lettering: the native pill button, then the terms in two serif lines.
    private var signIn:some View {
        VStack(spacing:14) {
            Button(action:login) {
                Label {Text(loginLabel)} icon: {
                    if account.phase == .waitingForBrowser || account.phase == .signingIn {ProgressView().controlSize(.small)}
                    else {Image(systemName:"globe")}
                }
            }.nativePill().controlSize(.extraLarge)
                .foregroundStyle(Color.primary)   // system label colour; `.primary` would inherit the page's white
                .disabled(account.phase == .signingIn)
            if case .failed(let message)=account.phase {
                Text(message).font(.system(size:10.5,design:.serif)).foregroundStyle(Color(red:0.7,green:0.14,blue:0.12))
                    .multilineTextAlignment(.center).frame(width:240).fixedSize(horizontal:false,vertical:true)
            }
            VStack(spacing:1) {
                Text("by signing up u agree to our").foregroundStyle(Color(white:0.52))
                Text("Terms of service and Privacy Policy.").foregroundStyle(onboardingInk)
            }.font(.system(size:10.5,design:.serif)).multilineTextAlignment(.center)
                .accessibilityElement(children:.combine)
        }.fixedSize()
    }
    private var loginLabel:String {
        switch account.phase {
        case .waitingForBrowser: return "waiting for browser…"
        case .signingIn: return "signing in…"
        default: return account.user.map {"continue as \($0.name ?? $0.email ?? "you")"} ?? "login via browser"
        }
    }
    /// Opens the website's sign-in in the browser (clicking again starts a fresh one). Signing
    /// in moves the window on by itself (Host.syncAccount). Already signed in, which happens only
    /// when development builds replay this page, or no sign-in in this build: go straight on.
    private func login() {
        if account.signedIn || !account.configured {model.leaveWelcome()} else {account.signIn()}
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
    /// Step dots during first-run setup. No Back: signing in is done, and Sign Out lives in
    /// Settings → Account.
    private var progressHeader:some View {
        HStack(spacing:6) {
            if !revisiting {
                ForEach(0..<2,id:\.self) { i in Capsule().fill(.white.opacity(i == 1 ? 1:0.35)).frame(width:i == 1 ? 19:6,height:6) }
            }
        }.frame(maxWidth:.infinity).frame(height:32)
            .accessibilityElement().accessibilityLabel(revisiting ? "" : "Step 2 of 2").accessibilityHidden(revisiting)
    }
    private func title(_ eyebrow:String,_ heading:String,_ subtitle:String,compact:Bool)->some View {
        VStack(alignment:.leading,spacing:compact ? 6:9) {
            Text(eyebrow.uppercased()).font(.system(size:10,weight:.semibold)).tracking(1.6).foregroundStyle(.white.opacity(0.78))
            Text(heading).font(.system(size:compact ? 29:36,weight:.bold,design:.default)).tracking(-1.3).fixedSize(horizontal:false,vertical:true)
            Text(subtitle).font(.system(size:compact ? 12:14)).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal:false,vertical:true)
        }.shadow(color:.black.opacity(0.2),radius:10,y:1)   // stays legible over passing clouds
    }
    private func permissionsPage(compact:Bool)->some View {
        Group {
            if revisiting {
                title("Permissions","Check your permissions.","Yapper needs all four to hear you and type where you speak.",compact:compact)
            } else {
                title("Permissions","Let’s get you set up.","A few permissions let Yapper write wherever you speak.",compact:compact)
            }
            VStack(spacing:0) {
                permissionRow("Microphone",detail:"Hear your voice",symbol:"mic",granted:model.microphone,compact:compact) {
                    if AVCaptureDevice.authorizationStatus(for:.audio) == .notDetermined {
                        AVCaptureDevice.requestAccess(for:.audio){_ in DispatchQueue.main.async{model.refreshPermissions()}}
                    } else {openPrivacy("Privacy_Microphone")}
                }
                divider
                permissionRow("Speech Recognition",detail:"Turn speech into text",symbol:"waveform",granted:model.speech,compact:compact) {
                    if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                        SFSpeechRecognizer.requestAuthorization{_ in DispatchQueue.main.async{model.refreshPermissions()}}
                    } else {openPrivacy("Privacy_SpeechRecognition")}
                }
                divider
                permissionRow("Accessibility",detail:"Insert at your cursor",symbol:"cursorarrow.rays",granted:model.accessibility,compact:compact) {model.requestAccessibility();PermissionDragHelper.shared.open(.accessibility)}
                divider
                permissionRow("Input Monitoring",detail:"Use your global shortcut",symbol:"keyboard",granted:model.inputMonitoring,compact:compact) {model.requestInputMonitoring();PermissionDragHelper.shared.open(.inputMonitoring)}
            }.padding(.horizontal,compact ? 12:16).background(.white,in:RoundedRectangle(cornerRadius:18))
                .shadow(color:Color(red:0.1,green:0.2,blue:0.4).opacity(0.12),radius:16,y:6)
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
                }.font(.system(size:12,weight:.medium)).foregroundStyle(onboardingInk.opacity(0.78))   // sits on the pale fade
                if revisiting {
                    primary("Done",enabled:!busy) {model.refreshPermissions();model.finishSetup()}
                } else {
                    primary("Continue",enabled:allGranted && !busy) {model.refreshPermissions();model.finishSetup()}
                    // Setup shows once: skipping it is fine, the main window then says what's off.
                    if !allGranted {
                        Button("Set up later") {model.finishSetup()}
                            .buttonStyle(.plain).font(.system(size:11,weight:.medium))
                            .foregroundStyle(onboardingInk.opacity(0.6)).disabled(busy)
                    }
                }
            }.frame(maxWidth:.infinity)   // keep Continue centred when "Need help?" is hidden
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
        // Same native pill as "login via browser".
        Button(action:action) {Text(label).frame(minWidth:140)}
            .nativePill().controlSize(.extraLarge).foregroundStyle(Color.primary).disabled(!enabled)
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
                helpStep("2","If Yapper is not listed, drag it in from the floating Yapper tile (or click + and choose Yapper.app), then turn its switch on.")
                helpStep("3","Return to Yapper. If macOS requests a restart, quit and reopen the same app.")
            }.padding(12).background(Color(nsColor:NSColor(white:0.95,alpha:1)),in:RoundedRectangle(cornerRadius:12))
            HStack(spacing:8) {
                Button {NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])} label:{Label("Show in Finder",systemImage:"folder")}.buttonStyle(.borderedProminent)
                Button {NSPasteboard.general.clearContents();NSPasteboard.general.setString(Bundle.main.bundleURL.path,forType:.string);permissions.copiedPath=true} label:{Text(permissions.copiedPath ? "Copied!":"Copy app path")}.buttonStyle(.bordered)
            }.controlSize(.small)
            HStack {Button("Accessibility") {PermissionDragHelper.shared.open(.accessibility)};Button("Input Monitoring") {PermissionDragHelper.shared.open(.inputMonitoring)};Spacer()}.controlSize(.small)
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
