import AppKit
import SwiftUI
import ApplicationServices
import CoreAudio
import os

final class Host: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    var model: FlowModel!
    var status: NSStatusItem?
    var wasActiveAtRelease = false
    var recordingStart: Date?
    var recordingEnd: Date?
    var check = CommandLine.arguments.contains("--check")
    var ready = false
    private var onboardingShortcutsSuspended = false
    /// The window's own frame, kept while sign-in and setup fill it as the onboarding card.
    private var frameBeforeOnboarding: NSRect?
    private var replies: ReplyInbox?
    /// Notices at the top of the screen: Live on/off, earphones connecting, the sound moving.
    private let soundOutputs = SoundOutputWatcher()
    private var dataFolder = URL(fileURLWithPath: NSTemporaryDirectory())

    lazy var voice: Dictation = Dictation(onState: { [weak self] state, message in
        guard let self, let model=self.model else { return }
        if state == "processing" {
            self.wasActiveAtRelease = NSApp.isActive
            self.recordingEnd = Date()
        }
        if state == "recording" && self.recordingStart == nil { self.recordingStart = Date(); self.recordingEnd = nil }
        if state == "idle" || state == "error" { self.recordingStart = nil; self.recordingEnd = nil }
        // Any new recording interrupts an answer being read aloud, so the mic doesn't hear it.
        if state == "requesting" { MainActor.assumeIsolated { Speaker.shared.stop() } }
        model.speechState=state;model.speechMessage=message
        // The teleprompter stops listening while you dictate, so the two never hear the same words.
        MainActor.assumeIsolated { TeleprompterModel.shared.dictating = ["requesting","recording","processing"].contains(state) }
    }, onFinal: { [weak self] raw, id, mode in
        guard let self, let model=self.model else { return }
        let duration = self.recordingStart.map { Int((self.recordingEnd ?? Date()).timeIntervalSince($0) * 1000) } ?? 0
        // Only Live is away from the screen: it gets summaries, answers read back and the agent
        // detours below. Hold to talk and Hands-free behave the same way at the desk.
        let live = mode == .live
        // "ChatGPT, …" / "Claude, …" goes to that app; history keeps the message without the name.
        if let route = AgentRoute.parse(raw) {
            Logger(subsystem:"studio.yapper.local",category:"Routing").notice("Dictation for \(route.agent.name, privacy: .public), mode: \(mode.rawValue, privacy: .public)")
            // At the desk with ChatGPT open: the message goes into the chat on screen. That chat
            // can't report back over MCP, so no summary is expected (no request id, no tag).
            // Live always gets a summary, so it runs through Codex below instead.
            let onScreen = route.agent == .chatGPT && !(live && CodexRunner.executable != nil)
                && route.agent.appURL.flatMap { route.agent.running(at: $0) } != nil
            // The tag lets the agent's report (via yapper-mcp) find this dictation again.
            let requestID=String(UUID().uuidString.prefix(4))
            var extra:[String:Any]=["agent":route.agent.name,"mode":mode.rawValue,"live":live]
            if !onScreen { extra["requestID"]=requestID }
            let result=model.recordTranscript(route.message,duration:duration,extra:extra)
            self.voice.rememberTranscript(result.text)
            if onScreen {
                self.voice.send(result.text,to:route.agent,id:id){sent in if !sent {model.notify("Could not send to \(route.agent.name). Text is available for copying.")}}
                return
            }
            // ChatGPT closed, or Live: run the request through ChatGPT's own Codex in the background and
            // show its answer as the summary.
            if route.agent == .chatGPT, CodexRunner.executable != nil {
                self.voice.finishInHub(id)
                let folder=self.dataFolder.appendingPathComponent("agent-runs")
                CodexRunner.run(result.text,workFolder:folder){ [weak self] reply in
                    if self?.model.attachReply(reply,to:requestID) != true { self?.model.notify("ChatGPT: \(reply["summary"] as? String ?? "")") }
                }
                return
            }
            let tagged=result.text+" (Yapper #\(requestID))"
            self.voice.send(tagged,to:route.agent,id:id){ [weak self] sent in
                guard sent else { model.notify("Could not send to \(route.agent.name). Text is available for copying."); return }
                // Claude reports over yapper-mcp only where that connection is set up (not in its
                // Code sessions), so also read the answer off its window; the first one wins.
                guard route.agent == .claude, let pid=route.agent.appURL.flatMap({ route.agent.running(at: $0) })?.processIdentifier else { return }
                ReplyWatcher.watch(pid:pid,sent:tagged){ [weak self] reply in
                    guard let self, self.model.history.first(where:{ $0.requestID == requestID })?.reply == nil else { return }
                    _ = self.model.attachReply(reply,to:requestID)
                }
            }
            return
        }
        // Live into ChatGPT's or Claude's window: once the message is sent, read the answer
        // back from that window and show it summarized under the bubble.
        let front=NSWorkspace.shared.frontmostApplication
        let watched=live ? front.flatMap(Agent.owning) : nil
        let requestID=String(UUID().uuidString.prefix(4))
        var extra:[String:Any]=["mode":mode.rawValue,"live":live]
        if let agent=watched { extra["agent"]=agent.name;extra["requestID"]=requestID }
        let result=model.recordTranscript(raw,duration:duration,extra:extra)
        self.voice.rememberTranscript(result.text)
        if let agent=watched, let pid=front?.processIdentifier {
            self.voice.insert(result.text,id:id){ [weak self] inserted,submitted in
                guard let self else { return }
                if !inserted { model.notify("Could not insert. Text is available for copying.") }
                guard submitted else {
                    _ = self.model.attachReply(["summary":"Not sent to \(agent.name), so there's no answer to summarize.","bullets":[],"at":ProfileStore.stamp(),"failed":true],to:requestID)
                    return
                }
                ReplyWatcher.watch(pid:pid,sent:result.text){ [weak self] reply in _ = self?.model.attachReply(reply,to:requestID) }
            }
            return
        }
        // Dictated while Yapper itself was in front: it shows in the thread instead of being pasted.
        if self.wasActiveAtRelease && NSApp.isActive && result.saved { self.voice.finishInHub(id);return }
        self.voice.insert(result.text,id:id){inserted,_ in if !inserted {model.notify("Could not insert. Text is available for copying.")}}
    })

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Its own clean profile: "Yapper" for released copies, "Yapper Dev" for development
        // builds (DataFolder.swift). The old FlowDesk prototype's data stays untouched.
        let env=ProcessInfo.processInfo.environment
        if check && env["YAPPER_DATA_DIR"]==nil {FileHandle.standardError.write(Data("Set YAPPER_DATA_DIR to an isolated test directory.\n".utf8));exit(2)}
        if env["YAPPER_DATA_DIR"]==nil {DataFolder.moveDevelopmentData()}
        let disk=DiskState(folder:DataFolder.url())
        model=FlowModel(store:ProfileStore(disk:disk))
        dataFolder=disk.folder
        // The newer settings live in the profile too; test profiles never read the user's defaults.
        MainActor.assumeIsolated { YapperSettingsStore.shared.attach(model, legacy: env["YAPPER_DATA_DIR"] == nil ? .standard : UserDefaults(suiteName: "studio.yapper.test") ?? .standard) }
        if let latest=model.history.first {voice.rememberTranscript(latest.text)}
        if check {
            guard model.profileError==nil else{print("FAIL native profile");exit(1)}
            // Run twice against one test profile: the first run saves, the second checks it survived.
            if model.history.contains(where:{$0.text=="Hello from Yapper."}){print("PASS native restart: history preserved");exit(0)}
            let result=model.recordTranscript("Hello from Yapper.",duration:1000)
            print(result.saved && model.history.first?.text=="Hello from Yapper." ? "PASS native store":"FAIL native storage")
            exit(result.saved ? 0:1)
        }
        model.onConfig = { [weak self] in self?.syncVoice() }
        model.onShortcutSuspend={ [weak self] in self?.voice.suspendShortcuts() }
        model.onShortcutApply={ [weak self] config in self?.voice.installShortcuts(config) }
        model.onShortcutRestore={ [weak self] config in self?.voice.installShortcuts(config,allowPartial:true) }
        model.onLearnEarbuds={ [weak self] done in
            guard let self else{done(nil);return}
            self.voice.learnEarbudGesture(done)
        }
        model.onCancelEarbudLearning={ [weak self] in self?.voice.cancelEarbudLearning() }
        // "Read summary aloud": Live only (default), Always, or Never; the chat's speaker
        // button switches it on and off. Live reads only into earphones, never the Mac's speakers.
        model.onReplyAttached={ entry in
            guard let reply=entry.reply, !reply.failed else { return }
            MainActor.assumeIsolated {
                let mode=YapperSettingsStore.shared.readAloud
                if mode == .always || (mode == .handsFreeOnly && entry.live && Earphones.current() != nil) { Speaker.shared.say(Speaker.passage(reply)) }
            }
        }
        model.onToggleLive={ [weak self] in self?.voice.toggleLive() }
        model.accountKey={ MainActor.assumeIsolated { Account.shared.user?.id ?? "this-mac" } }
        MainActor.assumeIsolated {
            let prompter=TeleprompterModel.shared
            prompter.locale={ [weak self] in self?.model.locale ?? "en-US" }
            prompter.onOpenChange={ [weak self] open in self?.voice.setTeleprompter(open) }
            prompter.pillRect={ [weak self] in self?.voice.pillRect }
            prompter.showPage={ [weak self] in
                Store.shared.page = .teleprompter; Store.shared.showingSettings = false
                self?.showHome()
            }
        }
        voice.onLive={ [weak self] on in
            guard let self else { return }
            // Turning Live on starts a new session and shows it on the Live dictate page.
            if on && !self.model.liveOn {
                self.model.newSession()
                MainActor.assumeIsolated { Store.shared.page = .live; Store.shared.showingSettings = false }
            }
            self.model.liveOn=on
            self.status?.button?.image=YapperMark.menuBar
            self.status?.button?.setAccessibilityLabel(on ? "Yapper · Live dictate on":"Yapper")
            if !on { MainActor.assumeIsolated { Speaker.shared.stop() } }
        }
        voice.onLiveNotice={ [weak self] notice in
            guard let self else { return }
            self.voice.notify(.live(notice, useEarphones: { [weak self] earphones in
                // "Use earbuds": play the sound through them, then turn Live on once macOS has switched.
                AudioOutputs.makeDefault(earphones.id)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { self?.voice.turnLiveOn() }
            }, stopLive: { [weak self] in self?.voice.turnLiveOff() }))
        }
        soundOutputs.onEvent={ [weak self] event in
            let undo: (AudioOutput) -> Void = { old in AudioOutputs.makeDefault(old.id) }
            // Bluetooth earphones that connect without taking the sound: show their charge if macOS has it.
            if case .connected(let device, nil) = event, device.earphones == .bluetooth {
                EarphoneBattery.lookUp(device.name) { level in self?.voice.notify(.device(event, battery: level, undo: undo)) }
            } else {
                self?.voice.notify(.device(event, undo: undo))
            }
        }
        replies=ReplyInbox(folder:disk.folder.appendingPathComponent("replies")){ [weak self] reply,requestID in
            self?.model.attachReply(reply,to:requestID) ?? false
        }
        // Claude reports back through the yapper-mcp inside this app. If the app was moved since it
        // was connected, Claude would be pointed at a server that's gone: point it here again.
        if env["YAPPER_DATA_DIR"] == nil { ClaudeConnection.repairIfMoved() }
        // Test-only: with an isolated test profile, YAPPER_TEST_SEND="ChatGPT, …" runs that text through
        // the same path as a finished dictation, so routing can be checked without speaking.
        if env["YAPPER_DATA_DIR"] != nil, let typed=env["YAPPER_TEST_SEND"], !typed.isEmpty {
            let live=env["YAPPER_TEST_LIVE"] != nil || env["YAPPER_TEST_HANDSFREE"] != nil
            DispatchQueue.main.asyncAfter(deadline:.now()+2){ [weak self] in self?.voice.deliverTyped(typed,mode:live ? .live : .dictate) }
        }
        #if YAPPER_DEV
        // Development builds: YAPPER_PREVIEW_ISLAND=1 plays the island's notices after launch.
        if env["YAPPER_PREVIEW_ISLAND"] != nil { DispatchQueue.main.asyncAfter(deadline:.now()+2){ [weak self] in self?.previewIsland() } }
        #endif
        // Siri-style window: wide, unified toolbar (traffic lights centred in a 52 pt bar), no
        // portrait aspect lock. SiriMainView draws the toolbar buttons and the dark theme.
        window=NSWindow(contentRect:NSRect(x:0,y:0,width:914,height:680),
                        styleMask:[.titled,.closable,.miniaturizable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
        window.contentMinSize=NSSize(width:700,height:420)
        window.title="Yapper";window.titleVisibility = .hidden;window.titlebarAppearsTransparent=true
        let toolbar=NSToolbar(identifier:"YapperToolbar");window.toolbar=toolbar;window.toolbarStyle = .unified
        window.isMovableByWindowBackground = true
        window.contentView=NSHostingView(rootView:AppRootView(model:model))
        window.delegate=self;window.isReleasedWhenClosed=false;window.center()
        window.setFrameAutosaveName("Yapper.Main")
        MainActor.assumeIsolated { Updates.shared.start() }   // release builds only
        menus();ready=true;model.refreshPermissions()
        // Sign-in, first-run setup or the main window, by the rules in AppFlow.swift.
        MainActor.assumeIsolated { Account.shared.onSignInChange={ [weak self] in self?.syncAccount() } }
        syncAccount()
        syncVoice()
        if !model.setupShown {model.shortcutStatus=voice.installShortcuts(model.shortcutConfig,allowPartial:true) ?? ""}
        window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        #if !YAPPER_DEV
        // Opened from the DMG or Downloads: offer to move into Applications, so updates work.
        DispatchQueue.main.asyncAfter(deadline:.now()+1){ MainActor.assumeIsolated { AppMover.offerIfNeeded() } }
        #endif
    }

    /// Feeds sign-in state into the window's routing. Signing out closes Settings, so the next
    /// sign-in starts on the main window.
    func syncAccount() {
        MainActor.assumeIsolated {
            let account=Account.shared
            if !account.signedIn {Store.shared.showingSettings=false}
            model.updateFlow { flow in
                flow.signInRequired=account.configured;flow.signedIn=account.signedIn
                if account.signedIn {flow.replayWelcome=false}
            }
        }
    }
    func syncVoice() {
        guard let model else{return}
        voice.localeIdentifier=model.locale;voice.showBar=model.showBar;voice.contextWords=model.contextWords
        voice.microphoneUID=model.settings["microphoneUID"] as? String ?? ""
        voice.setEarbudGesture(model.earbudGesture)
        voice.setLiveInputs(allowed:ready && !model.setupShown && !model.shortcutEditorOpen,earbudTaps:model.bluetoothEarbudsEnabled)
        MainActor.assumeIsolated {
            let s=YapperSettingsStore.shared
            voice.liveSends=s.autoSend;voice.liveCommandReturn=s.sendKey == .commandReturn
            voice.chimes=s.sounds;voice.recordSystemAudio=s.systemAudio;voice.handsFreeSilence=TimeInterval(s.silenceStop.rawValue)
        }
        soundOutputs.setEnabled(ready && !check && model.deviceNotices)
        // The main window is always the dark Siri look; sign-in and setup keep their light design.
        if let window { window.appearance = NSAppearance(named: model.setupShown ? .aqua : .darkAqua) }
        fitWindowToOnboarding()
        if ready && !model.shortcutEditorOpen {
            if model.setupShown {
                if !onboardingShortcutsSuspended {voice.suspendShortcuts();onboardingShortcutsSuspended=true}
            } else if onboardingShortcutsSuspended {
                onboardingShortcutsSuspended=false
                model.shortcutStatus=voice.installShortcuts(model.shortcutConfig,allowPartial:true) ?? ""
            } else {voice.refreshShortcutPermissions()}
        }
    }
    /// Sign-in and setup are one 920 × 500 card (OnboardingView): the window takes that size,
    /// without the toolbar or resizing, then gets its own frame back for the main window.
    private func fitWindowToOnboarding() {
        guard let window, let model else{return}
        if model.setupShown {
            guard frameBeforeOnboarding == nil else{return}
            frameBeforeOnboarding=window.frame
            window.toolbar?.isVisible=false
            window.styleMask.remove(.resizable)
            let card=NSSize(width:920,height:500)
            var frame=window.frame
            frame.origin.x+=(frame.width-card.width)/2;frame.origin.y+=(frame.height-card.height)/2
            frame.size=card
            window.setFrame(frame,display:true,animate:false)
        } else if let saved=frameBeforeOnboarding {
            frameBeforeOnboarding=nil
            window.styleMask.insert(.resizable)
            window.toolbar?.isVisible=true
            window.setFrame(saved,display:true,animate:false)
        }
    }
    /// A sign-in link can start Yapper and arrive before its window exists; the window then
    /// shows when launching finishes.
    @objc func showHome() {guard let window else{return};window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)}
    @objc func showSettings() {showHome();MainActor.assumeIsolated { Store.shared.showingSettings = true }}
    /// Settings → About with the feedback form open (Yapper menu and menu-bar menu).
    @objc func showFeedback() {showHome();MainActor.assumeIsolated { let s=Store.shared;s.settingsTab = .about;s.showingSettings = true;s.feedbackOpen = true }}
    @objc func showOnboarding() {showHome();model.replayWelcome()}
    /// Also in the menu-bar menu; opens the window so you see the empty session.
    @objc func showPermissions() {showHome();model.requestSetup()}
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {showHome();return true}
    func applicationShouldTerminateAfterLastWindowClosed(_ sender:NSApplication)->Bool {false}
    func applicationDidBecomeActive(_ notification:Notification) {if ready && !check{model.refreshPermissions();syncVoice();replies?.scan()}}
    func applicationWillTerminate(_ notification:Notification) {TextDelivery.restorePendingClipboard()}
    /// yapper://auth/callback from the browser after "login via browser".
    func application(_ application:NSApplication,open urls:[URL]) {
        MainActor.assumeIsolated { for url in urls where Account.shared.handle(url) {showHome()} }
    }
    @MainActor @objc func signOut() {Account.shared.signOut()}
    @objc func copyLastTranscript() {voice.copyLastTranscript()}
    /// Same as pressing the hands-free shortcut twice.
    @objc func toggleLive() {voice.toggleLive()}
    /// Opens the latest script in the prompter, or closes it (same as the pill's button).
    @objc func toggleTeleprompter() {MainActor.assumeIsolated { TeleprompterModel.shared.toggle() }}
    #if YAPPER_DEV
    /// Development builds: plays every island notice once, with this Mac's devices where possible.
    @objc func previewIsland() {
        let speakers=AudioOutputs.all().first{ $0.earphones == nil } ?? AudioOutput(id:0,uid:"speakers",name:"MacBook Air Speakers",transport:kAudioDeviceTransportTypeBuiltIn)
        let buds=Earphones.connected().first ?? AudioOutput(id:0,uid:"buds",name:"AirPods Pro",transport:kAudioDeviceTransportTypeBluetooth)
        let wired=AudioOutput(id:0,uid:"jack",name:"MacBook Air Speakers",transport:kAudioDeviceTransportTypeBuiltIn,headphoneJack:true)
        let samples:[IslandNotice]=[
            .device(.connected(buds,movedFrom:speakers),undo:{ _ in }),
            .live(.on(buds,earbudTaps:true),useEarphones:{ _ in },stopLive:{}),
            .live(.off,useEarphones:{ _ in }),
            .device(.soundMoved(from:buds,to:speakers),undo:{ _ in }),
            .live(.needsOutput(buds,current:speakers),useEarphones:{ _ in }),
            .device(.connected(wired,movedFrom:nil),undo:{ _ in }),
            .device(.connected(buds,movedFrom:nil),battery:75,undo:{ _ in }),
            .device(.disconnected(buds,nowOn:speakers),undo:{ _ in }),
            .live(.offDisconnected(buds),useEarphones:{ _ in }),
            .live(.needsEarphones,useEarphones:{ _ in }),
        ]
        for (i,notice) in samples.enumerated() {
            DispatchQueue.main.asyncAfter(deadline:.now()+Double(i)*4.2){ [weak self] in self?.voice.dismissNotice()
                DispatchQueue.main.asyncAfter(deadline:.now()+0.5){ self?.voice.notify(notice) } }
        }
    }
    #endif
    @objc func testInsertion() {voice.testInsertion();model.notify("Focus an empty text field now")}
    func menus() {
        let bar=NSMenu(),app=NSMenu()
        let root=NSMenuItem();root.submenu=app;bar.addItem(root)
        app.addItem(withTitle:"Settings…",action:#selector(showSettings),keyEquivalent:",").target=self
        MainActor.assumeIsolated { if let update=Updates.shared.menuItem() {app.addItem(update)} }
        app.addItem(withTitle:"Send Feedback…",action:#selector(showFeedback),keyEquivalent:"").target=self
        app.addItem(withTitle:"Set up permissions…",action:#selector(showPermissions),keyEquivalent:"").target=self
        app.addItem(withTitle:"Copy last transcript",action:#selector(copyLastTranscript),keyEquivalent:"").target=self
        app.addItem(withTitle:"Live dictate",action:#selector(toggleLive),keyEquivalent:"").target=self
        app.addItem(withTitle:"Teleprompter",action:#selector(toggleTeleprompter),keyEquivalent:"").target=self
        #if YAPPER_DEV   // development builds only (build.sh); releases never show these
        app.addItem(.separator())
        app.addItem(withTitle:"Run onboarding…",action:#selector(showOnboarding),keyEquivalent:"").target=self
        app.addItem(withTitle:"Test insertion…",action:#selector(testInsertion),keyEquivalent:"").target=self
        app.addItem(withTitle:"Preview island notices",action:#selector(previewIsland),keyEquivalent:"").target=self
        #endif
        app.addItem(.separator())
        app.addItem(withTitle:"Sign Out",action:#selector(signOut),keyEquivalent:"").target=self
        app.addItem(.separator());app.addItem(withTitle:"Quit Yapper",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenu(title:"Edit")
        for (title,selector,key) in [("Undo","undo:","z"),("Cut","cut:","x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle:title,action:NSSelectorFromString(selector),keyEquivalent:key)
        }
        let item=NSMenuItem();item.submenu=edit;bar.addItem(item)
        let win=NSMenu(title:"Window");win.addItem(withTitle:"Close Window",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        let w=NSMenuItem();w.submenu=win;bar.addItem(w);NSApp.mainMenu=bar
        let tray=NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        tray.button?.image=YapperMark.menuBar
        let menu=NSMenu();menu.addItem(withTitle:"Open Yapper",action:#selector(showHome),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Live dictate",action:#selector(toggleLive),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Teleprompter",action:#selector(toggleTeleprompter),keyEquivalent:"").target=self
        menu.addItem(.separator())
        menu.addItem(withTitle:"Settings…",action:#selector(showSettings),keyEquivalent:"").target=self
        MainActor.assumeIsolated { if let update=Updates.shared.menuItem() {menu.addItem(update)} }
        menu.addItem(withTitle:"Send Feedback…",action:#selector(showFeedback),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Set up permissions…",action:#selector(showPermissions),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Copy last transcript",action:#selector(copyLastTranscript),keyEquivalent:"").target=self
        #if YAPPER_DEV
        menu.addItem(withTitle:"Run onboarding…",action:#selector(showOnboarding),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Test insertion…",action:#selector(testInsertion),keyEquivalent:"").target=self
        menu.addItem(withTitle:"Preview island notices",action:#selector(previewIsland),keyEquivalent:"").target=self
        #endif
        menu.addItem(.separator());menu.addItem(withTitle:"Quit Yapper",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        tray.menu=menu;status=tray
    }
}

extension Host: NSMenuItemValidation {
    /// Menu items follow the screen rules (AppFlow): the main window's commands only on the
    /// main window, and nothing that skips the sign-in page.
    func validateMenuItem(_ item:NSMenuItem)->Bool {
        switch item.action {
        case #selector(signOut)?: return MainActor.assumeIsolated {Account.shared.signedIn}
        case #selector(showSettings)?,#selector(showPermissions)?: return model.screen == .main
        case #selector(showOnboarding)?: return model.screen != .signIn
        case #selector(toggleLive)?:
            // A tick while Live is on; turning it on needs the main window (its result shows there).
            item.state=model.liveOn ? .on:.off
            return model.liveOn || model.screen == .main
        case #selector(toggleTeleprompter)?:
            item.state=MainActor.assumeIsolated { TeleprompterModel.shared.isOpen } ? .on:.off
            return model.screen == .main
        default: return true
        }
    }
}
