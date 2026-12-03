import AppKit
import SwiftUI

func flowColor(_ light:NSColor,_ dark:NSColor)->Color { Color(nsColor:NSColor(name:nil){ appearance in appearance.bestMatch(from:[.aqua,.darkAqua]) == .darkAqua ? dark : light }) }
let paper = flowColor(.white,NSColor(white:0.075,alpha:1))
let ink = Color.primary
let muted = Color.secondary
let line = flowColor(NSColor(white:0.91,alpha:1),NSColor(white:0.22,alpha:1))
let selection = flowColor(NSColor(white:0.95,alpha:1),NSColor(white:0.16,alpha:1))
let dockSurface = flowColor(.white,NSColor(white:0.10,alpha:1))

struct FlowDeskView: View {
    @ObservedObject var model:FlowModel
    var body:some View {
        Group {
            if model.onboardingOpen { OnboardingView(model:model).preferredColorScheme(.light) }
            else { RootView().environment(Store.shared).environmentObject(model) }
        }
    }
    private var mainWindow:some View {
        GeometryReader { geo in
            let compact=geo.size.width<390
            ZStack {
                paper.ignoresSafeArea()
                VStack(spacing:0) {
                    HStack {
                        Spacer()
                        Button {
                            model.go(model.page == .settings ? .dictate : .settings)
                        } label: {
                            Image(systemName:model.page == .settings ? "xmark" : "gearshape")
                                .font(.system(size:17,weight:.regular))
                                .frame(width:32,height:32)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(muted)
                        .help(model.page == .settings ? model.tr("Close settings","設定を閉じる","సెట్టింగ్‌లను మూసివేయండి") : model.tr("Settings","設定","సెట్టింగ్‌లు"))
                        .accessibilityLabel(model.page == .settings ? model.tr("Close settings","設定を閉じる","సెట్టింగ్‌లను మూసివేయండి") : model.tr("Settings","設定","సెట్టింగ్‌లు"))
                    }
                    .padding(.bottom,8)
                    Group {
                        if let error=model.profileError { VStack(alignment:.leading,spacing:8){Text("Could not open profile").font(.headline);Text(error).font(.callout).foregroundStyle(muted)}.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading).padding(34) }
                        else if model.page == .settings { GeneralPreferencesView(model:model) }
                        else { HistoryView(model:model,compact:compact) }
                    }
                    .frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.top)
                    if model.page != .settings { footer.padding(.top,12).padding(.bottom,compact ? 16:20) }
                }
                .padding(.horizontal,compact ? 24:34).padding(.top,8)
                .animation(.easeInOut(duration:0.17),value:model.page)
            }.foregroundStyle(ink)
            .overlay(alignment:.bottomTrailing) { CornerResizeHandle().frame(width:25,height:25).padding(2) }
        }.preferredColorScheme(model.theme == "dark" ? .dark : model.theme == "light" ? .light : nil)
    }
    private var shortcutHint:String {
        let hold=model.shortcutConfig.hold
        if let key=hold.first(where:{$0.isFn}) ?? hold.first {let title=key.isFn ? "Fn":key.display;return model.tr("Hold \(title) to dictate","\(title) を長押しして音声入力","డిక్టేట్ చేయడానికి \(title) నొక్కి ఉంచండి")}
        if let key=model.shortcutConfig.handsFree.first {let title=key.isFn ? "Fn":key.display;return model.tr("Press \(title) to dictate","\(title) を押して音声入力","డిక్టేట్ చేయడానికి \(title) నొక్కండి")}
        return model.tr("Set a dictation shortcut in Settings","設定でショートカットを追加","సెట్టింగ్‌లలో షార్ట్‌కట్ ఎంచుకోండి")
    }
    private var footer:some View {
        VStack(spacing:6) {
            if model.recording || model.waiting || model.speechState == "error" {
                HStack(spacing:7) {
                    Text(model.speechMessage.isEmpty ? "Listening…" : model.speechMessage).lineLimit(2)
                    if model.recording || model.waiting {
                        Button(action:model.onCancel) {Image(systemName:"xmark").font(.system(size:9,weight:.semibold)).frame(width:20,height:20)}
                            .buttonStyle(.plain).accessibilityLabel("Cancel dictation")
                    }
                }
            } else if !model.toast.isEmpty { Text(model.toast) }
            Text(shortcutHint)
        }
        .font(.system(size:12))
        .foregroundStyle(muted)
        .multilineTextAlignment(.center)
        .frame(maxWidth:.infinity,minHeight:20)
    }
}

private struct HistoryGroup:Identifiable {let date:Date;let rows:[TranscriptEntry];var id:Date{date}}
private func dayLabel(_ date:Date,_ model:FlowModel)->String {let c=Calendar.current;if c.isDateInToday(date){return model.tr("Today","今日","ఈ రోజు")};if c.isDateInYesterday(date){return model.tr("Yesterday","昨日","నిన్న")};return date.formatted(.dateTime.month(.wide).day().year().locale(Locale(identifier:model.appLanguage)))}
private struct HistoryView:View {
    @ObservedObject var model:FlowModel
    let compact:Bool
    @StateObject private var position=HistoryScrollPosition()
    private var groups:[HistoryGroup]{
        Dictionary(grouping:model.history,by:{Calendar.current.startOfDay(for:$0.date)}).map{HistoryGroup(date:$0.key,rows:$0.value)}.sorted{$0.date>$1.date}
    }
    var body:some View {
        ScrollView {
            LazyVStack(alignment:.leading,spacing:0){
                if groups.isEmpty {VStack(spacing:7){Image(systemName:"waveform").font(.system(size:25)).foregroundStyle(muted.opacity(0.65));Text(model.saveHistory ? model.tr("No dictations yet","音声入力履歴はありません","డిక్టేషన్‌లు లేవు"):model.tr("History disabled","履歴は無効です","చరిత్ర నిలిపివేయబడింది")).font(.system(size:14,weight:.medium));Text(model.tr("Your dictations will appear here.","音声入力の履歴がここに表示されます。","మీ డిక్టేషన్‌లు ఇక్కడ కనిపిస్తాయి.")).font(.system(size:12)).foregroundStyle(muted)}.frame(maxWidth:.infinity).padding(.top,60)}
                ForEach(groups){group in
                    Text(dayLabel(group.date,model)).font(.system(size:13,weight:.medium)).foregroundStyle(muted).padding(.top,group.id==groups.first?.id ? 5:22).padding(.bottom,18)
                    ForEach(group.rows){entry in HistoryRow(model:model,entry:entry,copy:{model.copy(entry.text)})}
                }
            }.frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,8).padding(.bottom,8).background(ScrollPositionProbe(position:position))
        }.padding(.horizontal,-8).scrollIndicators(.hidden)
        .overlay(alignment:.trailing) { DottedScrollbar(position:position).offset(x:compact ? 18:28) }
    }
}
private struct HistoryRow:View {
    @ObservedObject var model:FlowModel
    let entry:TranscriptEntry;let copy:()->Void
    private var hover:Bool{model.hoverHistoryID==entry.id}
    var body:some View {
        ZStack(alignment:.topTrailing){
            Button(action:copy){VStack(alignment:.leading,spacing:6){Text(entry.date.formatted(.dateTime.hour().minute())).font(.system(size:11)).foregroundStyle(muted);Text(entry.text).font(.custom("Georgia",size:16)).foregroundStyle(ink).multilineTextAlignment(.leading).lineSpacing(4)}.padding(.horizontal,11).padding(.vertical,10).frame(maxWidth:.infinity,alignment:.leading).contentShape(Rectangle())}
                .buttonStyle(.plain).accessibilityLabel(entry.date.formatted(date:.omitted,time:.shortened)+", "+entry.text).accessibilityHint("Copy transcript")
            if hover {Button(action:copy){Image(systemName:"doc.on.doc").font(.system(size:13)).frame(width:25,height:24)}.buttonStyle(.plain).foregroundStyle(muted).help("Copy transcript").accessibilityLabel("Copy transcript").padding(5).background(paper,in:RoundedRectangle(cornerRadius:7)).padding(4)}
        }.background(hover ? selection.opacity(0.5):Color.clear,in:RoundedRectangle(cornerRadius:9)).onHover{inside in if inside{model.hoverHistoryID=entry.id}else if hover{model.hoverHistoryID=nil}}.padding(.horizontal,-11).padding(.bottom,12)
    }
}

struct NativeNoteEditor:NSViewRepresentable {
    @ObservedObject var model:FlowModel
    final class Coordinator:NSObject,NSTextViewDelegate {var parent:NativeNoteEditor;init(_ parent:NativeNoteEditor){self.parent=parent};func textDidChange(_ notification:Notification){if let view=notification.object as? NSTextView,view.string != parent.model.draftBody{parent.model.setBody(view.string)}}}
    func makeCoordinator()->Coordinator{Coordinator(self)}
    func makeNSView(context:Context)->NSScrollView{
        let scroll=NSScrollView();scroll.drawsBackground=false;scroll.hasVerticalScroller=true;scroll.scrollerStyle = .overlay;scroll.borderType = .noBorder
        let editor=NSTextView(frame:.zero)
        editor.isRichText=false;editor.importsGraphics=false;editor.drawsBackground=false
        editor.textColor=NSColor(red:0.16,green:0.14,blue:0.12,alpha:1);editor.insertionPointColor = .black
        editor.font=NSFont(name:"Georgia",size:17) ?? .systemFont(ofSize:17)
        editor.textContainerInset = .zero;editor.textContainer?.lineFragmentPadding=0;editor.textContainer?.widthTracksTextView=true
        editor.isVerticallyResizable=true;editor.isHorizontallyResizable=false;editor.autoresizingMask=[.width]
        editor.minSize = .zero;editor.maxSize=NSSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        editor.delegate=context.coordinator;editor.string=model.draftBody;editor.setAccessibilityLabel("Note text")
        scroll.documentView=editor;model.editor=editor;model.focusEditor();return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){context.coordinator.parent=self;guard let editor=scroll.documentView as? NSTextView else{return};if editor.string != model.draftBody{let old=editor.selectedRange();editor.string=model.draftBody;let length=(editor.string as NSString).length;editor.setSelectedRange(NSRange(location:min(old.location,length),length:0))}}
    static func dismantleNSView(_ scroll:NSScrollView,coordinator:Coordinator){if let editor=scroll.documentView as? NSTextView,coordinator.parent.model.editor === editor{coordinator.parent.model.editor=nil};(scroll.documentView as? NSTextView)?.delegate=nil}
}

private struct ScratchpadView:View {
    @ObservedObject var model:FlowModel
    var body:some View {
        VStack(alignment:.leading,spacing:10){
            HStack{if !model.noteList{Button{model.showNotes()}label:{Image(systemName:"chevron.left").font(.system(size:15)).frame(width:28,height:28)}.buttonStyle(.plain).help("All notes").accessibilityLabel("All notes")}else{Text("Scratchpad").font(.system(size:20,weight:.semibold))};Spacer();Button{model.openNote(nil)}label:{Image(systemName:"plus").font(.system(size:18)).frame(width:28,height:28)}.buttonStyle(.plain).help("New note").accessibilityLabel("New note").keyboardShortcut("n",modifiers:.command)}.foregroundStyle(muted)
            if model.noteList {
                TextField("Search notes",text:$model.noteSearch).textFieldStyle(.roundedBorder).font(.system(size:12))
                ScrollView{LazyVStack(alignment:.leading,spacing:12){ForEach(model.notes.filter{model.noteSearch.isEmpty || ($0.title+" "+$0.body).localizedCaseInsensitiveContains(model.noteSearch)}){note in Button{model.openNote(note)}label:{VStack(alignment:.leading,spacing:5){Text(note.title.isEmpty ? "Untitled":note.title).font(.custom("Georgia",size:16));Text(note.body).lineLimit(2).font(.system(size:12)).foregroundStyle(muted)}.frame(maxWidth:.infinity,alignment:.leading).padding(8)}.buttonStyle(.plain).contextMenu{Button(note.pinned ? "Unpin":"Pin"){model.pin(note)};Button("Delete",role:.destructive){model.noteDeleteID=note.id;model.confirmNoteDelete=true}};Divider().overlay(line)}}}
            } else {
                TextField("Untitled",text:Binding(get:{model.draftTitle},set:model.setTitle)).textFieldStyle(.plain).font(.custom("Georgia",size:30)).foregroundStyle(ink).accessibilityLabel("Note title").padding(.top,4)
                ZStack(alignment:.topLeading){
                    NativeNoteEditor(model:model).frame(minHeight:90)
                    if model.draftBody.isEmpty{Text("Start writing or dictate a note…").font(.custom("Georgia",size:17)).foregroundStyle(muted.opacity(0.65)).allowsHitTesting(false).padding(.top,1)}
                }.frame(maxHeight:.infinity)
                HStack {Text(model.noteSaveStatus).font(.system(size:11)).foregroundStyle(muted);Spacer();if model.currentNote != nil{Menu{Button("Copy"){model.copy(model.draftBody)};Button("Version history"){model.showVersions=true};Button("Delete note",role:.destructive){model.noteDeleteID=model.draftID;model.confirmNoteDelete=true}}label:{Image(systemName:"ellipsis").font(.system(size:17))}.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:30).foregroundStyle(muted).accessibilityLabel("Note options")}}
            }
        }.onAppear{if model.draftID==nil{model.openNote(model.notes.first)}}.alert("Delete note?",isPresented:$model.confirmNoteDelete){Button("Cancel",role:.cancel){};Button("Delete",role:.destructive){if let id=model.noteDeleteID{model.deleteNote(id)}}}message:{Text("This removes the saved note and its versions from this Mac.")}
        .sheet(isPresented:$model.showVersions){VersionHistoryView(model:model)}
    }
}

private struct VersionHistoryView:View {
    @ObservedObject var model:FlowModel
    private var versions:[[String:Any]] {Array((model.currentNote?.versions ?? []).reversed())}
    var body:some View {
        VStack(alignment:.leading,spacing:15){
            Text("Version history").font(.title2)
            ScrollView{VStack(alignment:.leading,spacing:9){ForEach(versions.indices,id:\.self){i in versionRow(versions[i],index:i)}}}
            Button("Done"){model.showVersions=false}
        }.padding(24).frame(width:340,height:410).background(paper)
    }
    private func versionRow(_ v:[String:Any],index:Int)->some View {
        Button{model.restoreVersion(v);model.showVersions=false}label:{VStack(alignment:.leading){Text(v["title"] as? String ?? "Untitled").font(.headline);Text(v["body"] as? String ?? "").lineLimit(3);Text(v["at"] as? String ?? "").font(.caption).foregroundStyle(muted)}.frame(maxWidth:.infinity,alignment:.leading).padding(8)}.buttonStyle(.plain).disabled(index==0)
    }
}

private struct PreferencesView:View {
    @ObservedObject var model:FlowModel
    let languages=[("en-US","English (United States)"),("en-IN","English (India)"),("en-GB","English (United Kingdom)"),("hi-IN","Hindi"),("ja-JP","Japanese"),("fr-FR","French"),("de-DE","German"),("es-ES","Spanish")]
    var body:some View {ScrollView{VStack(alignment:.leading,spacing:0){
        Text("Settings").font(.system(size:22,weight:.semibold)).padding(.bottom,16)
        section("Key access")
        row("Push to talk",hint:model.shortcutConfig.hold.map(\.display).joined(separator:" · ").isEmpty ? "Not assigned":model.shortcutConfig.hold.map(\.display).joined(separator:" · ")){Button("Change",action:model.editShortcuts).controlSize(.small).disabled(model.recording || model.waiting)}
        row("Hands-free",hint:model.shortcutConfig.handsFree.map(\.display).joined(separator:" · ").isEmpty ? "Not assigned":model.shortcutConfig.handsFree.map(\.display).joined(separator:" · ")){Button("Change",action:model.editShortcuts).controlSize(.small).disabled(model.recording || model.waiting)}
        if !model.shortcutStatus.isEmpty{Text(model.shortcutStatus).font(.system(size:11)).foregroundStyle(.red).padding(.top,6)}
        section("Dictation");row("Language"){Picker("Language",selection:Binding(get:{model.locale},set:{model.setSetting("locale",$0)})){ForEach(languages,id:\.0){item in Text(item.1).tag(item.0)};if !languages.contains(where:{$0.0==model.locale}){Text(model.locale).tag(model.locale)}}.labelsHidden().frame(width:145).controlSize(.small)}
        row("Floating bar"){HStack(spacing:8){Button("Preview",action:model.onPreviewBar).controlSize(.small).disabled(!model.showBar || model.recording || model.waiting);toggle(model.showBar){model.setSetting("showBar",$0)}}}
        section("Permissions");row("Accessibility",hint:model.accessibility ? nil:"Required for inserting into other apps."){if model.accessibility{granted()}else{Button("Allow…",action:model.requestAccessibility).controlSize(.small)}}
        row("Input Monitoring"){if model.inputMonitoring{granted()}else{Button("Allow…",action:model.requestInputMonitoring).controlSize(.small)}}
        row("Test insertion",hint:"Focus a text field within 5 seconds."){Button("Test",action:model.onTestInsertion).controlSize(.small).disabled(!model.accessibility)}
        section("History");row("Save transcripts"){toggle(model.saveHistory){if $0{model.setHistory(true)}else{model.confirmHistoryDisable=true}}}
    }.padding(.bottom,8)}.onAppear{model.refreshPermissions()}.sheet(isPresented:$model.shortcutEditorOpen,onDismiss:model.endShortcutEditing){ShortcutEditorView(model:model)}.alert("Turn off history?",isPresented:$model.confirmHistoryDisable){Button("Cancel",role:.cancel){};Button("Keep existing history"){model.setHistory(false)};Button("Delete saved history",role:.destructive){model.setHistory(false,clear:true)}}message:{Text("New dictations will no longer be stored. Choose whether to keep existing transcripts.")}}
    private func section(_ title:String)->some View{Text(title.uppercased()).font(.system(size:10,weight:.semibold)).tracking(0.85).foregroundStyle(muted).padding(.top,20).padding(.bottom,8)}
    private func row<C:View>(_ label:String,hint:String?=nil,@ViewBuilder control:()->C)->some View{VStack(spacing:0){HStack(spacing:12){VStack(alignment:.leading,spacing:3){Text(label).font(.system(size:13));if let hint{Text(hint).font(.system(size:11)).foregroundStyle(muted)}};Spacer();control()}.padding(.vertical,10);Rectangle().fill(line).frame(height:1)}}
    private func keycap(_ text:String)->some View{Text(text).font(.system(size:11,weight:.medium)).foregroundStyle(muted).padding(.horizontal,8).padding(.vertical,5).background(selection,in:RoundedRectangle(cornerRadius:6))}
    private func granted()->some View{Label("Granted",systemImage:"checkmark").font(.system(size:12)).foregroundStyle(muted)}
    private func toggle(_ value:Bool,action:@escaping(Bool)->Void)->some View{Toggle("",isOn:Binding(get:{value},set:action)).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(ink)}
}

struct ShortcutEditorView:View {
    @ObservedObject var model:FlowModel
    @State private var keyboardDevices:[String]=[]
    private let captureTint=Color(red:0.59,green:0.40,blue:0.77)

    var body:some View{
        VStack(alignment:.leading,spacing:16){
            HStack{Text("Key access").font(.system(size:22,weight:.semibold));Spacer();Button{model.shortcutEditorOpen=false}label:{Image(systemName:"xmark").font(.system(size:16,weight:.medium)).frame(width:28,height:28)}.buttonStyle(.plain).accessibilityLabel("Close shortcuts")}
            Text("Choose shortcuts using your Mac or external keyboard.").font(.system(size:13)).foregroundStyle(muted)
            ScrollView{
                VStack(spacing:12){
                    keyboardAccess
                    group(.hold,title:"Push to talk",detail:"Hold the shortcut while speaking.")
                    group(.handsFree,title:"Hands-free mode",detail:"Press once to start, again to stop.")
                }.padding(.bottom,4)
            }
            if !model.shortcutError.isEmpty{Text(model.shortcutError).font(.system(size:12)).foregroundStyle(Color(red:0.72,green:0.16,blue:0.14)).fixedSize(horizontal:false,vertical:true)}
            HStack{Button("Reset to default",action:model.resetShortcuts).buttonStyle(.bordered);Spacer();Button("Done",action:model.applyShortcutDraft).buttonStyle(.borderedProminent).tint(.black).disabled(model.shortcutCapture != nil)}.controlSize(.large)
        }.padding(22).frame(width:430,height:560).background(paper).foregroundStyle(ink)
            .onAppear{refreshAccess()}
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)){_ in refreshAccess()}
            .onReceive(NotificationCenter.default.publisher(for:NSApplication.didResignActiveNotification)){_ in model.stopCapture()}
    }
    private var keyboardAccess:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Label("Keyboard access",systemImage:"keyboard").font(.system(size:14,weight:.semibold))
                Spacer()
                Button(model.shortcutTesting ? "Stop test":"Test keyboard"){
                    refreshAccess();model.testKeyboard()
                }.buttonStyle(.bordered).controlSize(.small)
            }
            if !keyboardDevices.isEmpty{
                Label(keyboardDevices.joined(separator:" · "),systemImage:"checkmark.circle")
                    .font(.system(size:11)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
            if model.shortcutTesting{
                VStack(alignment:.leading,spacing:8){
                    HStack{
                        if model.shortcutLiveLabels.isEmpty{
                            Text("Press keys on either keyboard…").font(.system(size:12)).foregroundStyle(muted)
                        }else{keys(model.shortcutLiveLabels,active:true)}
                        Spacer()
                    }.padding(9).background(dockSurface,in:RoundedRectangle(cornerRadius:8))
                        .overlay(RoundedRectangle(cornerRadius:8).strokeBorder(captureTint,lineWidth:1.5))
                    if !model.shortcutTestResult.isEmpty{
                        Label("Detected: "+model.shortcutTestResult,systemImage:"checkmark.circle.fill").font(.system(size:12)).foregroundStyle(.green)
                    }
                }
            }else{
                Text("Test the keys before assigning a shortcut. If your external Fn key sends no event, try Right Option / Alt or Right Control.").font(.system(size:11)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)
            }
            permission("Input Monitoring",granted:model.inputMonitoring){
                model.stopCapture();model.requestInputMonitoring();openPrivacy("Privacy_ListenEvent")
            }
            permission("Accessibility",granted:model.accessibility){
                model.stopCapture();model.requestAccessibility();openPrivacy("Privacy_Accessibility")
            }
            if !model.shortcutStatus.isEmpty{
                Text(model.shortcutStatus).font(.system(size:11)).foregroundStyle(.orange).fixedSize(horizontal:false,vertical:true)
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(selection.opacity(0.48),in:RoundedRectangle(cornerRadius:13))
    }
    private func refreshAccess(){model.refreshPermissions();keyboardDevices=KeyboardDevices.names()}
    private func permission(_ title:String,granted:Bool,action:@escaping()->Void)->some View{
        HStack{
            Text(title).font(.system(size:12));Spacer()
            if granted{Label("Granted",systemImage:"checkmark").font(.system(size:11)).foregroundStyle(.green)}
            else{Button("Allow…",action:action).buttonStyle(.bordered).controlSize(.small)}
        }
    }
    private func openPrivacy(_ pane:String){
        if let url=URL(string:"x-apple.systempreferences:com.apple.preference.security?"+pane){NSWorkspace.shared.open(url)}
    }
    private func group(_ role:ShortcutRole,title:String,detail:String)->some View{
        VStack(alignment:.leading,spacing:10){
            Text(title).font(.system(size:15,weight:.semibold));Text(detail).font(.system(size:12)).foregroundStyle(muted)
            ForEach(model.shortcutDraft[role].indices,id:\.self){index in
                let binding=model.shortcutDraft[role][index]
                let capturing=model.shortcutCapture==FlowModel.CaptureTarget(role:role,index:index)
                HStack(spacing:8){
                    if capturing{
                        captureField
                        Button("Cancel",action:model.stopCapture).font(.system(size:11)).buttonStyle(.plain)
                    }else{
                        Button{model.captureShortcut(role,index:index)}label:{
                            HStack{keys(binding.labels);Spacer(minLength:4);Image(systemName:"pencil").frame(width:24,height:24)}
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Edit shortcut").accessibilityLabel("Edit \(title) shortcut \(index+1)")
                    }
                    Button{model.removeShortcut(role,index:index)}label:{Image(systemName:"trash").frame(width:24,height:24)}.buttonStyle(.plain).help("Remove shortcut").accessibilityLabel("Remove \(title) shortcut \(index+1)")
                }.padding(8).background(dockSurface,in:RoundedRectangle(cornerRadius:9)).overlay(RoundedRectangle(cornerRadius:9).strokeBorder(capturing ? captureTint:line,lineWidth:capturing ? 1.5:1))
            }
            if model.shortcutCapture==FlowModel.CaptureTarget(role:role,index:nil){
                HStack{captureField;Button("Cancel",action:model.stopCapture).font(.system(size:11)).buttonStyle(.plain)}.padding(9)
                    .background(dockSurface,in:RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(captureTint,lineWidth:1.5))
            }else if model.shortcutDraft[role].count<4{
                Button{model.captureShortcut(role,index:nil)}label:{Label(model.shortcutDraft[role].isEmpty ? "Add shortcut":"Add another",systemImage:"plus").font(.system(size:12,weight:.medium)).padding(.vertical,4)}
                    .buttonStyle(.plain).foregroundStyle(muted).accessibilityLabel("Add \(title) shortcut")
            }
            if model.shortcutCapture?.role==role{
                Text("Press your keys together, then release to confirm. Esc cancels.").font(.system(size:11)).foregroundStyle(muted)
                HStack(spacing:5){
                    preset("Fn",.fn)
                    preset("Right Alt",.rightOption)
                    preset("Right Ctrl",.rightControl)
                    preset("Ctrl + Space",.controlSpace)
                }
            }
            if model.shortcutDraft[role].contains(where:{$0.isModifierOnly}) && !model.accessibility && !model.inputMonitoring{
                Text("Allow keyboard access above to use modifier shortcuts outside Yapper.").font(.system(size:11)).foregroundStyle(muted)
            }
        }.padding(14).frame(maxWidth:.infinity,alignment:.leading).background(selection.opacity(0.48),in:RoundedRectangle(cornerRadius:13))
    }
    private var captureField:some View{
        HStack{
            if model.shortcutLiveLabels.isEmpty{Text("Press keys…").font(.system(size:12)).foregroundStyle(muted)}
            else{keys(model.shortcutLiveLabels,active:true)}
            Spacer(minLength:0)
        }
    }
    private func preset(_ title:String,_ binding:ShortcutBinding)->some View{
        Button(title){model.useShortcutPreset(binding)}.font(.system(size:10,weight:.medium)).buttonStyle(.bordered).controlSize(.small)
    }
    private func keys(_ labels:[String],active:Bool=false)->some View{
        HStack(spacing:4){ForEach(labels.indices,id:\.self){i in
            Text(labels[i]).font(.system(size:11,weight:.medium)).lineLimit(1)
                .padding(.horizontal,6).padding(.vertical,4)
                .background(active ? captureTint.opacity(0.20):selection,in:RoundedRectangle(cornerRadius:5))
                .foregroundStyle(active ? captureTint:ink)
        }}
    }
}
