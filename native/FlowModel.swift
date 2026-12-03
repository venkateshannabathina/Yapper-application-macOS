import AppKit
import SwiftUI
import ApplicationServices
import AVFoundation
import Speech

enum FlowPage: String, CaseIterable { case dictate, scratchpad, settings }
enum OnboardingStep: String { case welcome, permissions }
struct TranscriptEntry: Identifiable {
    /// What an agent (Claude, Codex) reported back through yapper-mcp.
    struct Reply { let summary: String; let bullets: [String]; var failed = false }
    let id: String; let text: String; let date: Date
    /// Set when the dictation was sent to an assistant ("Hey Claude, …").
    let agent: String?; let requestID: String?; let reply: Reply?
    /// Dictated hands-free (earbud double-tap or the hands-free shortcut).
    let handsFree: Bool
    init?(_ raw:[String:Any]) {
        guard let id=raw["id"] as? String,let text=raw["text"] as? String else{return nil}
        self.id=id;self.text=text;date=ProfileStore.date(raw["createdAt"] as? String ?? "")
        agent=raw["agent"] as? String;requestID=raw["requestID"] as? String;handsFree=raw["handsFree"] as? Bool ?? false
        reply=(raw["reply"] as? [String:Any]).flatMap{r in (r["summary"] as? String).map{Reply(summary:$0,bullets:r["bullets"] as? [String] ?? [],failed:r["failed"] as? Bool ?? false)}}
    }
}
struct NoteEntry: Identifiable {
    let id:String;let title:String;let body:String;let createdAt:String;let updatedAt:String;let pinned:Bool;let versions:[[String:Any]]
    init?(_ raw:[String:Any]) { guard let id=raw["id"] as? String else{return nil};self.id=id;title=raw["title"] as? String ?? "";body=raw["body"] as? String ?? "";createdAt=raw["createdAt"] as? String ?? ProfileStore.stamp();updatedAt=raw["updatedAt"] as? String ?? createdAt;pinned=raw["pinned"] as? Bool ?? false;versions=raw["versions"] as? [[String:Any]] ?? [] }
}

final class FlowModel: ObservableObject {
    let store: ProfileStore
    @Published private(set) var profile:[String:Any] { didSet { rebuildLists() } }
    /// Parsed once per profile change. Views read these on every refresh (live dictation text
    /// refreshes several times a second), so they must not re-parse the whole history each time.
    private(set) var history:[TranscriptEntry]=[]
    private(set) var notes:[NoteEntry]=[]
    private func rebuildLists() {
        history=(profile["history"] as? [[String:Any]] ?? []).compactMap(TranscriptEntry.init).sorted{$0.date>$1.date}
        notes=(profile["notes"] as? [[String:Any]] ?? []).compactMap(NoteEntry.init).sorted{if $0.pinned != $1.pinned{return $0.pinned};return $0.updatedAt>$1.updatedAt}
    }
    @Published var page:FlowPage = .dictate
    @Published var speechState="idle"
    @Published var speechMessage=""
    @Published var accessibility=false
    @Published var inputMonitoring=false
    @Published var toast=""
    @Published var profileError:String? = nil
    @Published var noteList=false
    @Published var draftTitle=""
    @Published var draftBody=""
    @Published var draftID:String? = nil
    @Published var noteSaveStatus="Draft"
    @Published var hoverHistoryID:String?
    @Published var noteSearch=""
    @Published var showVersions=false
    @Published var noteDeleteID:String?
    @Published var confirmNoteDelete=false
    @Published var confirmHistoryDisable=false
    @Published var shortcutEditorOpen=false
    @Published var onboardingOpen=false
    @Published var onboardingStep:OnboardingStep = .welcome
    @Published var shortcutDraft=ShortcutConfiguration.defaults
    @Published var shortcutError=""
    @Published var shortcutStatus=""
    struct CaptureTarget:Equatable {let role:ShortcutRole;let index:Int?}
    @Published var shortcutCapture:CaptureTarget?
    @Published var shortcutLiveLabels:[String]=[]
    @Published var shortcutTesting=false
    @Published var shortcutTestResult=""
    private var shortcutMonitor:Any?
    private var shortcutReader=ShortcutCaptureReader()
    private var shortcutsApplied=false
    private var createdAt=ProfileStore.stamp()
    private var toastWork:DispatchWorkItem?
    weak var editor:NSTextView?
    var onConfig:()->Void = {}
    var onRecord:()->Void = {}
    var onCancel:()->Void = {}
    var onTestInsertion:()->Void = {}
    var onPreviewBar:()->Void = {}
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
    var theme:String{settings["theme"] as? String ?? "light"}
    var appLanguage:String{settings["appLanguage"] as? String ?? "en"}
    var preferredLanguages:[String]{let saved=settings["preferredLanguages"] as? [String] ?? [locale];return saved.contains(locale) ? saved : [locale]+saved}
    func tr(_ english:String,_ japanese:String,_ telugu:String)->String {appLanguage == "ja" ? japanese : appLanguage == "te" ? telugu : english}
    func saveLanguages(_ languages:[String],active:String){guard languages.contains(active) else{return};if change({p in var s=p["settings"] as? [String:Any] ?? [:];s["preferredLanguages"]=languages;s["locale"]=active;p["settings"]=s}){onConfig()}}
    var shortcutConfig:ShortcutConfiguration{ShortcutConfiguration(settings:settings)}
    var bluetoothEarbudsEnabled:Bool{settings["bluetoothEarbudsEnabled"] as? Bool ?? true}
    var showBar:Bool{settings["showBar"] as? Bool ?? true}
    var saveHistory:Bool{settings["saveHistory"] as? Bool ?? true}
    var contextWords:[String]{(profile["dictionary"] as? [[String:Any]] ?? []).compactMap{$0["word"] as? String}+(profile["snippets"] as? [[String:Any]] ?? []).compactMap{$0["trigger"] as? String}}
    var waiting:Bool{["requesting","processing"].contains(speechState)}
    var recording:Bool{speechState=="recording"}
    var currentNote:NoteEntry?{notes.first{$0.id==draftID}}
    var permissionsReady:Bool {
        AVCaptureDevice.authorizationStatus(for:.audio) == .authorized &&
        SFSpeechRecognizer.authorizationStatus() == .authorized && accessibility && inputMonitoring
    }
    // Start the shipping onboarding once, independently of prototype setup.
    // Existing transcript history is never reset when the onboarding version changes.
    var onboardingCompleted:Bool { (settings["onboardingVersion"] as? Int ?? 0) >= 1 }

    func beginOnboarding(at step:OnboardingStep = .welcome) {
        guard !recording,!waiting else{return}
        onboardingStep=step;onboardingOpen=true
        if !onboardingCompleted {setSetting("onboardingStage",step.rawValue)}
        else {onConfig()}
    }
    func moveOnboarding(to step:OnboardingStep) {
        guard !recording,!waiting else{return};onboardingStep=step
        if !onboardingCompleted {setSetting("onboardingStage",step.rawValue)}
    }
    func finishOnboarding() {
        guard onboardingOpen,onboardingStep == .permissions,!recording,!waiting else{return}
        refreshPermissions()
        guard permissionsReady else{return}
        guard change({p in var s=p["settings"] as? [String:Any] ?? [:];s["onboardingSeen"]=true;s["onboardingVersion"]=1;s.removeValue(forKey:"onboardingStage");p["settings"]=s}) else{return}
        onboardingOpen=false;go(.dictate);onConfig()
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
    func testKeyboard(){
        if shortcutTesting{stopCapture();return}
        stopCapture();shortcutError="";shortcutTestResult="";shortcutTesting=true
        beginShortcutMonitor()
    }
    func useShortcutPreset(_ binding:ShortcutBinding){acceptShortcut(binding)}
    private func beginShortcutMonitor(){
        shortcutMonitor=NSEvent.addLocalMonitorForEvents(matching:[.keyDown,.keyUp,.flagsChanged]){[weak self] event in
            guard let self,self.shortcutCapture != nil || self.shortcutTesting else{return event}
            switch self.shortcutReader.event(event) {
            case .none: break
            case .changed(let labels):
                self.shortcutError="";self.shortcutLiveLabels=labels
            case .complete(let binding):
                if self.shortcutTesting {
                    self.shortcutTestResult=binding.display
                    self.shortcutReader=ShortcutCaptureReader();self.shortcutLiveLabels=[]
                }else{self.acceptShortcut(binding)}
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
        shortcutMonitor=nil;shortcutCapture=nil;shortcutTesting=false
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
    func recordTranscript(_ raw:String,duration:Int,extra:[String:Any]=[:])->(text:String,saved:Bool){do{let result=try store.transcript(raw,duration:duration,extra:extra);if result.saved{profile=result.profile};return(result.text,result.saved)}catch{notify("Transcript could not be saved");return(raw,false)}}
    func copy(_ text:String){NSPasteboard.general.clearContents();NSPasteboard.general.setString(text,forType:.string);notify("Copied")}
    func go(_ next:FlowPage){
        guard next != page else{return};if page == .scratchpad && !saveDraft(){return};page=next
        if next == .scratchpad { if draftID==nil{openNote(notes.first)}else{noteList=false;focusEditor()} }
        if next == .settings {refreshPermissions()}
    }
    func openNote(_ note:NoteEntry?){
        if draftID != nil && !saveDraft(){return};draftID=note?.id ?? UUID().uuidString;createdAt=note?.createdAt ?? ProfileStore.stamp();draftTitle=note?.title ?? "";draftBody=note?.body ?? "";noteSaveStatus=note==nil ? "Draft":"Saved locally";noteList=false;focusEditor()
    }
    func showNotes(){if saveDraft(){noteList=true;editor=nil}}
    func focusEditor(){DispatchQueue.main.async{[weak self] in guard let self,self.page == .scratchpad,!self.noteList,let editor=self.editor else{return};editor.window?.makeFirstResponder(editor)}}
    func setTitle(_ title:String){draftTitle=String(title.prefix(100));_ = saveDraft()}
    func setBody(_ body:String){draftBody=body;_ = saveDraft()}
    @discardableResult func saveDraft(kind:String="typed")->Bool{
        guard let id=draftID else{return true};do{guard profileError==nil else{return false};try store.saveNote(id:id,title:draftTitle,body:draftBody,createdAt:createdAt,kind:kind);profile=try store.load();noteSaveStatus=currentNote==nil ? "Draft":"Saved locally";return true}catch{noteSaveStatus="Save failed";notify("Could not save note");return false}
    }
    func pin(_ note:NoteEntry){_ = change{p in var ns=p["notes"] as? [[String:Any]] ?? [];if let i=ns.firstIndex(where:{$0["id"] as? String==note.id}){ns[i]["pinned"] = !note.pinned};p["notes"]=ns}}
    func deleteNote(_ id:String){if change({p in var ns=p["notes"] as? [[String:Any]] ?? [];ns.removeAll{$0["id"] as? String==id};p["notes"]=ns}) && draftID==id{draftID=nil;draftTitle="";draftBody="";noteList=true}}
    func restoreVersion(_ version:[String:Any]){draftTitle=version["title"] as? String ?? "";draftBody=version["body"] as? String ?? "";_ = saveDraft(kind:"restored");notify("Version restored")}
    struct NoteTarget {let id:String;let selection:NSRange}
    func captureNoteTarget()->NoteTarget?{
        guard page == .scratchpad,!noteList,let id=draftID,let editor,editor.window?.firstResponder === editor else{return nil};return NoteTarget(id:id,selection:editor.selectedRange())
    }
    func insertIntoNote(_ text:String,target:NoteTarget?)->Bool{
        guard let target, let current=captureNoteTarget(),target.id==current.id,target.selection==current.selection,let editor else{return false}
        editor.insertText(text,replacementRange:target.selection);draftBody=editor.string;return saveDraft(kind:"dictated")
    }
    func refreshPermissions(){let a=AXIsProcessTrusted(),i=CGPreflightListenEventAccess();if accessibility != a{accessibility=a};if inputMonitoring != i{inputMonitoring=i}}
    func requestAccessibility(){let options=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary;_ = AXIsProcessTrustedWithOptions(options);refreshPermissions()}
    func requestInputMonitoring(){_ = CGRequestListenEventAccess();refreshPermissions()}
}
