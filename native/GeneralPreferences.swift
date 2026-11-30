import AppKit
import SwiftUI
import AVFoundation
import Speech

private let settingsCard = flowColor(NSColor(white:0.955,alpha:1),NSColor(white:0.13,alpha:1))
private let changeSurface = flowColor(NSColor(red:0.93,green:0.92,blue:0.90,alpha:1),NSColor(white:0.22,alpha:1))
private final class GeneralPreferencesState:ObservableObject {
    @Published var microphones:[MicrophoneDevice]=[]
    @Published var autoName:String?=nil
    @Published var languagesOpen=false
}
private final class SpeechLanguagesState:ObservableObject {
    @Published var chosen:[String]=[]
    @Published var active="en-US"
}

struct GeneralPreferencesView: View {
    @ObservedObject var model: FlowModel
    @StateObject private var state = GeneralPreferencesState()
    private var busy: Bool { model.recording || model.waiting }
    private var micUID: String { model.settings["microphoneUID"] as? String ?? "" }
    private var micName: String {
        if micUID.isEmpty { return model.tr("Auto-detect","自動検出","స్వయంచాలక గుర్తింపు") + (state.autoName.map { " (\($0))" } ?? "") }
        return state.microphones.first(where:{$0.uid == micUID})?.name ?? model.tr("Disconnected","未接続","కనెక్ట్ చేయబడలేదు")
    }
    private var shortcutName: String {
        let hold = model.shortcutConfig.hold.map{$0.isFn ? "Fn":$0.display}
        if !hold.isEmpty {
            let keys=hold.joined(separator:" / ")
            return model.tr("Hold \(keys) and speak.","\(keys) を長押しして話す。","\(keys) నొక్కి పట్టుకొని మాట్లాడండి.")
        }
        return model.tr("Choose a shortcut","ショートカットを選択","షార్ట్‌కట్ ఎంచుకోండి")
    }
    private func reloadMics() { state.microphones = Microphones.devices(); state.autoName = Microphones.defaultName }
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:17) {
                Text(model.tr("Settings","設定","సెట్టింగ్‌లు")).font(.system(size:23,weight:.semibold))
                VStack(spacing:0) {
                    row(model.tr("Key access","キーアクセス","కీ యాక్సెస్"), hint:shortcutName) {
                        changeButton { model.editShortcuts() }.disabled(busy)
                    }
                    separator
                    row(model.tr("Bluetooth earbuds","Bluetoothイヤホン","బ్లూటూత్ ఇయర్‌బడ్‌లు"),hint:model.tr("Play/Pause starts and submits dictation using a local microphone.","再生・一時停止で内蔵マイクから音声入力を開始・送信します。","ప్లే/పాజ్‌తో స్థానిక మైక్ ద్వారా డిక్టేషన్ ప్రారంభించి పంపండి.")) {
                        Toggle("Bluetooth earbuds",isOn:Binding(get:{model.bluetoothEarbudsEnabled},set:{model.setSetting("bluetoothEarbudsEnabled",$0)})).labelsHidden().toggleStyle(.switch).disabled(busy)
                    }
                    separator
                    row(model.tr("Microphone","マイク","మైక్రోఫోన్"), hint:micName) {
                        Menu { Button(model.tr("Auto-detect","自動検出","స్వయంచాలక గుర్తింపు")) { model.setSetting("microphoneUID", "") }
                            ForEach(state.microphones) { device in Button {model.setSetting("microphoneUID", device.uid)} label: { if micUID == device.uid {Label(device.name,systemImage:"checkmark")} else {Text(device.name)} } }
                        } label: { Text(model.tr("Change","変更","మార్చండి")).font(.system(size:12,weight:.semibold)).foregroundStyle(ink) }.menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width:94,height:34).background(changeSurface,in:RoundedRectangle(cornerRadius:9)).disabled(busy)
                    }
                    separator
                    row(model.tr("My languages","使用する言語","నా భాషలు"), hint:model.preferredLanguages.map(languageName).joined(separator:" · ")) {
                        changeButton { state.languagesOpen = true }.disabled(busy)
                    }
                    separator
                    row(model.tr("App Language","アプリの言語","యాప్ భాష"), hint:model.tr("Language of the app","アプリの表示言語","యాప్ ప్రదర్శన భాష")) {
                        Picker("App language",selection:Binding(get:{model.appLanguage},set:{model.setSetting("appLanguage",$0)})) { Text("English").tag("en"); Text("日本語").tag("ja"); Text("తెలుగు").tag("te") }.labelsHidden().pickerStyle(.menu).frame(width:108)
                    }
                    separator
                    row(model.tr("Theme","テーマ","థీమ్")) {
                        Picker("Theme",selection:Binding(get:{model.theme},set:{model.setSetting("theme",$0)})) {
                            Label(model.tr("Light","ライト","లైట్"),systemImage:"sun.max").tag("light")
                            Label(model.tr("Dark","ダーク","డార్క్"),systemImage:"moon").tag("dark")
                            Label(model.tr("System","システム","సిస్టమ్"),systemImage:"circle.lefthalf.filled").tag("system")
                        }.labelsHidden().pickerStyle(.menu).frame(width:108)
                    }
                }.padding(.horizontal,16).background(settingsCard,in:RoundedRectangle(cornerRadius:17))
            }.padding(.bottom,20)
        }.scrollIndicators(.hidden)
        .onAppear { reloadMics() }
        .onReceive(NotificationCenter.default.publisher(for:NSApplication.didBecomeActiveNotification)) { _ in reloadMics() }
        .sheet(isPresented:$model.shortcutEditorOpen,onDismiss:model.endShortcutEditing) { ShortcutEditorView(model:model) }
        .sheet(isPresented:$state.languagesOpen) { SpeechLanguagesView(model:model) }
    }
    private var separator: some View { Rectangle().fill(line).frame(height:1) }
    private var changeLabel: some View {
        Text(model.tr("Change","変更","మార్చండి")).font(.system(size:12,weight:.semibold)).frame(width:94,height:34).background(changeSurface,in:RoundedRectangle(cornerRadius:9)).foregroundStyle(ink)
    }
    private func changeButton(action:@escaping ()->Void)->some View {Button(action:action){changeLabel}.buttonStyle(.plain)}
    private func row<C:View>(_ title:String,hint:String?=nil,@ViewBuilder control:()->C)->some View {
        HStack(spacing:12) {
            VStack(alignment:.leading,spacing:7) { Text(title).font(.system(size:14,weight:.semibold)); if let hint {Text(hint).font(.system(size:12)).foregroundStyle(muted).fixedSize(horizontal:false,vertical:true)} }
            .frame(maxWidth:.infinity,alignment:.leading)
            control().frame(width:100)
        }.padding(.vertical,21)
    }
}

private func languageName(_ id:String)->String {
    let canonical = id.replacingOccurrences(of:"_",with:"-")
    if canonical.hasPrefix("te-") {return "Telugu (తెలుగు)"}
    if canonical.hasPrefix("ja-") {return "Japanese (日本語)"}
    return Locale(identifier:"en").localizedString(forIdentifier:canonical) ?? canonical
}

private struct SpeechLanguagesView: View {
    @ObservedObject var model: FlowModel
    @Environment(\.dismiss) var dismiss
    @StateObject private var state = SpeechLanguagesState()
    private var chosen:[String] { state.chosen }
    private var active:String { state.active }
    private var available: [String] {
        Array(Set(SFSpeechRecognizer.supportedLocales().map{$0.identifier.replacingOccurrences(of:"_",with:"-")} + chosen)).sorted{languageName($0)<languageName($1)}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:16) {
            Text(model.tr("My languages","使用する言語","నా భాషలు")).font(.title2.weight(.semibold))
            Text(model.tr("Choose languages and select one for dictation. Apple Speech uses the active language.","言語を選び、音声入力に使用する言語を指定します。","భాషలను ఎంచుకొని డిక్టేషన్ కోసం ఒక భాషను సక్రియం చేయండి.")).font(.callout).foregroundStyle(muted)
            Picker(model.tr("Active language","使用中の言語","సక్రియ భాష"),selection:$state.active) {ForEach(chosen,id:\.self){Text(languageName($0)).tag($0)}}
            ScrollView { LazyVStack(alignment:.leading,spacing:11) { ForEach(available,id:\.self) { lang in
                Toggle(languageName(lang),isOn:Binding(get:{chosen.contains(lang)},set:{ on in
                    if on { if !chosen.contains(lang) {state.chosen.append(lang)} }
                    else if chosen.count>1 { state.chosen.removeAll{$0==lang}; if active==lang {state.active=chosen[0]} }
                })).toggleStyle(.checkbox).disabled(chosen == [lang])
            } } }.frame(height:220)
            HStack {Button(model.tr("Cancel","キャンセル","రద్దు")){dismiss()};Spacer();Button(model.tr("Done","完了","పూర్తయింది")){model.saveLanguages(chosen,active:active);dismiss()}.buttonStyle(.borderedProminent).disabled(chosen.isEmpty)}
        }.padding(24).frame(width:350).background(paper).onAppear {state.chosen=model.preferredLanguages;state.active=model.locale}
    }
}

