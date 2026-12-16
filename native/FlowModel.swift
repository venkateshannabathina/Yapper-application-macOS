import AppKit
import SwiftUI
import ApplicationServices
import AVFoundation
import Speech

struct TranscriptEntry: Identifiable {
    /// What an agent (Claude, Codex) reported back through yapper-mcp.
    struct Reply { let summary: String; let bullets: [String]; var failed = false }
    let id: String; let text: String; let date: Date
    /// Set when the dictation was sent to an assistant ("Hey Claude, …").
    let agent: String?; let requestID: String?; let reply: Reply?
    /// Dictated in Live (earphones, away from the screen): its answer may be read aloud.
    /// Entries from before Live existed stored "handsFree" instead.
    let live: Bool
    /// The session it belongs to. Dictations from before sessions existed share one.
    let session: String
    init?(_ raw:[String:Any]) {
        guard let id=raw["id"] as? String,let text=raw["text"] as? String else{return nil}
        self.id=id;self.text=text;date=ProfileStore.date(raw["createdAt"] as? String ?? "")
        session=raw["session"] as? String ?? DictationSession.earlier
        agent=raw["agent"] as? String;requestID=raw["requestID"] as? String;live=raw["live"] as? Bool ?? raw["handsFree"] as? Bool ?? false
        reply=(raw["reply"] as? [String:Any]).flatMap{r in (r["summary"] as? String).map{Reply(summary:$0,bullets:r["bullets"] as? [String] ?? [],failed:r["failed"] as? Bool ?? false)}}
    }
}
/// A run of dictations the user keeps together, like a chat. It exists through its entries:
/// a new session has no record until its first dictation is saved.
struct DictationSession: Identifiable {
    static let earlier = "earlier"
    let id: String
    /// Newest first.
    let entries: [TranscriptEntry]
    var title: String { id == Self.earlier ? "Earlier Dictations" : entries.last?.text ?? "New Session" }
    var updated: Date { entries.first?.date ?? .distantPast }
}

final class FlowModel: ObservableObject {
    let store: ProfileStore
    @Published private(set) var profile:[String:Any] { didSet { rebuildLists() } }
    /// Parsed once per profile change. Views read these on every refresh (live dictation text
    /// refreshes several times a second), so they must not re-parse the whole history each time.
    private(set) var history:[TranscriptEntry]=[]
    /// Sessions with at least one dictation, most recently used first.
    private(set) var sessions:[DictationSession]=[]
    private func rebuildLists() {
        history=(profile["history"] as? [[String:Any]] ?? []).compactMap(TranscriptEntry.init).sorted{$0.date>$1.date}
        sessions=Dictionary(grouping:history,by:\.session).map{DictationSession(id:$0.key,entries:$0.value)}.sorted{$0.updated>$1.updated}
    }
    /// The session on screen, which new dictations join. Until one is chosen, the latest.
    var currentSessionID:String{settings["currentSession"] as? String ?? sessions.first?.id ?? UUID().uuidString}
    /// The current session's dictations, newest first (empty for a new session).
    var currentEntries:[TranscriptEntry]{sessions.first{$0.id==currentSessionID}?.entries ?? []}
    /// Starts an empty session; it's saved with its first dictation, so unused ones leave nothing behind.
    func newSession(){selectSession(UUID().uuidString)}
    func selectSession(_ id:String){
        guard id != settings["currentSession"] as? String else{return}
        change{p in var s=p["settings"] as? [String:Any] ?? [:];s["currentSession"]=id;p["settings"]=s}
    }
    /// Removes the session's dictations. If it was on screen, the next most recent one is shown.
    func deleteSession(_ id:String){
        change{p in
            p["history"]=(p["history"] as? [[String:Any]] ?? []).filter{($0["session"] as? String ?? DictationSession.earlier) != id}
            var s=p["settings"] as? [String:Any] ?? [:]
            if s["currentSession"] as? String == id {s.removeValue(forKey:"currentSession")}
            p["settings"]=s
        }
    }
    @Published var speechState="idle"
    @Published var speechMessage=""
    @Published var accessibility=false
    @Published var inputMonitoring=false
    @Published var microphone=false
    @Published var speech=false
    @Published var toast=""
    @Published var profileError:String? = nil
    @Published var shortcutEditorOpen=false
    /// Mirrors Dictation's Live switch (Dictation owns it; Host copies it here for Settings).
    @Published var liveOn=false
    var onToggleLive:()->Void = {}
    func toggleLive(){onToggleLive()}
    /// What the window shows; change it only through `updateFlow` (rules in AppFlow.swift).
    @Published private(set) var flow=AppFlow()
    @Published var shortcutDraft=ShortcutConfiguration.defaults
    @Published var shortcutError=""
    @Published var shortcutStatus=""
    struct CaptureTarget:Equatable {let role:ShortcutRole;let index:Int?}
    @Published var shortcutCapture:CaptureTarget?
    @Published var shortcutLiveLabels:[String]=[]
    private var shortcutMonitor:Any?
    private var shortcutReader=ShortcutCaptureReader()
    private var shortcutsApplied=false
    private var toastWork:DispatchWorkItem?
    var onConfig:()->Void = {}
    var onShortcutSuspend:()->Void = {}
    var onShortcutApply:(ShortcutConfiguration)->String? = {_ in nil}
    var onShortcutRestore:(ShortcutConfiguration)->String? = {_ in nil}

    init(store:ProfileStore) {
        self.store=store
        do {try store.initialize();profile=try store.load()}
        catch {profile=ProfileStore.initial;profileError="Local profile could not be opened. Its contents were preserved."}
        rebuildLists()  // didSet doesn't run for assignments made in init
    }
    var settings:[String:Any]{profile["settings"] as? [String:Any] ?? [:]}
    var locale:String{settings["locale"] as? String ?? "en-US"}
    var preferredLanguages:[String]{let saved=settings["preferredLanguages"] as? [String] ?? [locale];return saved.contains(locale) ? saved : [locale]+saved}
    func saveLanguages(_ languages:[String],active:String){guard languages.contains(active) else{return};if change({p in var s=p["settings"] as? [String:Any] ?? [:];s["preferredLanguages"]=languages;s["locale"]=active;p["settings"]=s}){onConfig()}}
    var shortcutConfig:ShortcutConfiguration{ShortcutConfiguration(settings:settings)}
    var bluetoothEarbudsEnabled:Bool{settings["bluetoothEarbudsEnabled"] as? Bool ?? true}
    var earbudGesture:BluetoothEarbuds.Gesture{BluetoothEarbuds.Gesture(rawValue:settings["earbudGesture"] as? String ?? "") ?? .playPause}
    /// Learns which command the user's earphones send (see BluetoothEarbuds.learn); set by Host.
    var onLearnEarbuds:(@escaping (BluetoothEarbuds.Gesture?)->Void)->Void = { $0(nil) }
    var onCancelEarbudLearning:()->Void = {}
    /// The pill's notices when earphones connect or go, or the sound moves (Settings → Voice).
    var deviceNotices:Bool{settings["deviceNotices"] as? Bool ?? true}
    var showBar:Bool{settings["showBar"] as? Bool ?? true}
    var saveHistory:Bool{settings["saveHistory"] as? Bool ?? true}
    var contextWords:[String]{(profile["dictionary"] as? [[String:Any]] ?? []).compactMap{$0["word"] as? String}+(profile["snippets"] as? [[String:Any]] ?? []).compactMap{$0["trigger"] as? String}}
    var waiting:Bool{["requesting","processing"].contains(speechState)}
    var recording:Bool{speechState=="recording"}
    var permissionsReady:Bool {microphone && speech && accessibility && inputMonitoring}
    /// Switched-off permissions, in the order the permissions page lists them.
    var missingPermissions:[String] {
        [("Microphone",microphone),("Speech Recognition",speech),("Accessibility",accessibility),("Input Monitoring",inputMonitoring)]
            .filter{!$0.1}.map{$0.0}
    }
    // First-run setup is finished once, independently of prototype setup.
    // Existing transcript history is never reset when the onboarding version changes.
    var onboardingCompleted:Bool { (settings["onboardingVersion"] as? Int ?? 0) >= 1 }

    var screen:AppScreen {flow.screen}
    /// Dictation and shortcuts pause while sign-in or setup fills the window.
    var setupShown:Bool {screen != .main}
    /// The one way to change what the window shows. Setup completion always comes from the
    /// profile; a broken profile keeps the main window, which explains the problem.
    func updateFlow(_ edit:(inout AppFlow)->Void) {
        guard profileError == nil else{return}
        var next=flow;edit(&next);next.setupDone=onboardingCompleted
        guard next != flow else{return}
        let screenChanged=next.screen != flow.screen
        flow=next
        if screenChanged {onConfig()}
    }
    /// The permissions page on request (banner, menu, Settings).
    func requestSetup() {guard !recording,!waiting else{return};refreshPermissions();updateFlow{$0.setupRequested=true}}
    /// Development builds: walk through sign-in and setup again.
    func replayWelcome() {guard !recording,!waiting else{return};updateFlow{$0.replayWelcome=true}}
    /// From the welcome page while already signed in: a replay goes on to setup.
    func leaveWelcome() {updateFlow{if $0.replayWelcome {$0.replayWelcome=false;$0.setupRequested=true}}}
    /// Continue, Set up later or Done on the permissions page. The first time, setup is
    /// recorded as finished, so it never takes over the window again.
    func finishSetup() {
        guard screen == .setup,!recording,!waiting else{return}
        if !onboardingCompleted {
            guard change({p in var s=p["settings"] as? [String:Any] ?? [:];s["onboardingSeen"]=true;s["onboardingVersion"]=1;s.removeValue(forKey:"onboardingStage");p["settings"]=s}) else{return}
        }
        updateFlow{$0.setupRequested=false}
    }

    func notify(_ message:String){toastWork?.cancel();toast=message;let job=DispatchWorkItem{[weak self] in self?.toast=""};toastWork=job;DispatchQueue.main.asyncAfter(deadline:.now()+2.5,execute:job)}
    func reload(){do{profile=try store.load()}catch{notify("Could not reload local profile")}}
    @discardableResult func change(_ f:(inout [String:Any])->Void)->Bool{do{guard profileError==nil else{return false};profile=try store.change(f);return true}catch{notify("Could not save local changes");return false}}
    func setSetting(_ key:String,_ value:Any){if change({p in var s=p["settings"] as? [String:Any] ?? [:];s[key]=value;p["settings"]=s}){onConfig()}}
    func editShortcuts(){
        guard !recording,!waiting else{return};shortcutDraft=shortcutConfig;shortcutError="";shortcutsApplied=false
        onShortcutSuspend();shortcutEditorOpen=true
    }
    func captureShortcut(_ role:ShortcutRole,index:Int?){
        stopCapture();shortcutError="";shortcutCapture=CaptureTarget(role:role,index:index)
        beginShortcutMonitor()
    }
    private func beginShortcutMonitor(){
        shortcutMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp,.flagsChanged,.otherMouseDown,.otherMouseUp]){[weak self] event in
            guard let self,self.shortcutCapture != nil else{return event}
            switch self.shortcutReader.event(event) {
            case .none: break
            case .changed(let labels):
                self.shortcutError="";self.shortcutLiveLabels=labels
            case .complete(let binding): self.acceptShortcut(binding)
            case .cancel: self.stopCapture();self.shortcutError=""
            case .error(let error):
                self.shortcutError=error;self.shortcutReader=ShortcutCaptureReader();self.shortcutLiveLabels=[]
            }
            return nil
        }
    }
    private func acceptShortcut(_ binding:ShortcutBinding){
        guard let target=shortcutCapture else{return}
        if let error=binding.validationError{shortcutError=error;shortcutReader=ShortcutCaptureReader();shortcutLiveLabels=[];return}
        var next=shortcutDraft;var entries=next[target.role]
        if let index=target.index,entries.indices.contains(index){entries[index]=binding}else{entries.append(binding)}
        next[target.role]=entries
        if let error=next.validationError{shortcutError=error;shortcutReader=ShortcutCaptureReader();shortcutLiveLabels=[];return}
        shortcutDraft=next;shortcutError="";stopCapture()
    }
    func stopCapture(){
        if let shortcutMonitor{NSEvent.removeMonitor(shortcutMonitor)}
        shortcutMonitor=nil;shortcutCapture=nil
        shortcutReader=ShortcutCaptureReader();shortcutLiveLabels=[]
    }
    func removeShortcut(_ role:ShortcutRole,index:Int){stopCapture();var entries=shortcutDraft[role];guard entries.indices.contains(index) else{return};entries.remove(at:index);shortcutDraft[role]=entries;shortcutError=""}
    func resetShortcuts(){stopCapture();shortcutDraft = .defaults;shortcutError=""}
    func applyShortcutDraft(){
        stopCapture();guard !recording,!waiting else{shortcutError="Finish the current dictation before changing shortcuts.";return};if let error=shortcutDraft.validationError{shortcutError=error;return}
        if let error=onShortcutApply(shortcutDraft){shortcutError=error;return}
        let json=shortcutDraft.json
        guard change({p in var s=p["settings"] as? [String:Any] ?? [:];s["shortcuts"]=json;s["functionKey"]=false;p["settings"]=s}) else{
            onShortcutSuspend();shortcutError="Could not save shortcuts. Please try again.";return
        }
        shortcutsApplied=true;shortcutStatus="";shortcutEditorOpen=false
    }
    func endShortcutEditing(){stopCapture();if !shortcutsApplied{shortcutStatus=onShortcutRestore(shortcutConfig) ?? ""};shortcutsApplied=false;shortcutError=""}
    func setHistory(_ enabled:Bool,clear:Bool=false){if change({p in var s=p["settings"] as? [String:Any] ?? [:];s["saveHistory"]=enabled;p["settings"]=s;if clear{p["history"]=[]}}){onConfig()}}
    /// Called with the entry each time an agent's reply is attached (Host reads it aloud).
    var onReplyAttached:((TranscriptEntry)->Void)?
    func attachReply(_ reply:[String:Any],to requestID:String)->Bool{
        do{guard try store.attachReply(reply,to:requestID) else{return false};reload()}catch{return false}
        if let entry=history.first(where:{$0.requestID==requestID}){onReplyAttached?(entry)}
        return true
    }
    func recordTranscript(_ raw:String,duration:Int,extra:[String:Any]=[:])->(text:String,saved:Bool){
        do{
            let result=try store.transcript(raw,duration:duration,session:currentSessionID,extra:extra)
            // Counted for the account whether or not the history keeps it.
            if !result.text.isEmpty{objectWillChange.send();insights.add(result.text,at:Date(),account:accountKey(),history:historyPairs)}
            if result.saved{profile=result.profile}
            return(result.text,result.saved)
        }catch{notify("Transcript could not be saved");return(raw,false)}
    }
    /// Words, dictations and streak for the signed-in account (Insights.swift), not the history.
    private lazy var insights=InsightsStore(folder:DataFolder.url())
    /// Who the counts belong to: the signed-in account's id (set by Host), else this Mac.
    var accountKey:()->String={"this-mac"}
    private func historyPairs()->[(Date,String)]{history.map{($0.date,$0.text)}}
    var insightsStats:DictationStats{DictationStats(insights.ledger(for:accountKey(),history:historyPairs))}
    func refreshPermissions(){
        let a=AXIsProcessTrusted(),i=CGPreflightListenEventAccess()
        let m=AVCaptureDevice.authorizationStatus(for:.audio) == .authorized,s=SFSpeechRecognizer.authorizationStatus() == .authorized
        if accessibility != a{accessibility=a};if inputMonitoring != i{inputMonitoring=i}
        if microphone != m{microphone=m};if speech != s{speech=s}
    }
    func requestAccessibility(){let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary;_ = AXIsProcessTrustedWithOptions(options);refreshPermissions()}
    func requestInputMonitoring(){_ = CGRequestListenEventAccess();refreshPermissions()}
}
