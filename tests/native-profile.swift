import Foundation

@main struct ProfileCheck {
    static func main() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("flowdesk-profile-test-"+UUID().uuidString)
        let store=ProfileStore(disk:DiskState(folder:folder))
        defer {try? FileManager.default.removeItem(at:folder)}
        try store.initialize()
        try store.change{p in
            p["legacyField"]="keep me"
            p["dictionary"]=[["from":"flow desk","word":"FlowDesk"]]
            p["history"]=[["id":"old-history","text":"Existing transcript","createdAt":"2026-11-23T10:00:00.123Z","durationMs":900]]
            p["notes"]=[["id":"old-note","title":"Existing note","body":"Old body","createdAt":"2026-11-23T10:00:00.123Z","updatedAt":"2026-11-23T10:00:00.123Z","pinned":true,"versions":[],"legacyNote":"keep me"]]
        }
        let initial=try store.load();assert((initial["history"] as? [[String:Any]])?.count==1)
        let result=try store.transcript("hello flow desk.",duration:1000);assert(result.text=="hello FlowDesk." && result.saved)
        try store.saveNote(id:"old-note",title:"Existing note",body:"Updated body",createdAt:"2026-11-23T10:00:00.123Z")
        let loaded=try store.load();let note=(loaded["notes"] as! [[String:Any]])[0]
        assert(note["pinned"] as? Bool==true && note["legacyNote"] as? String=="keep me")
        assert(note["body"] as? String=="Updated body" && (note["versions"] as? [[String:Any]])?.count==2)
        assert(loaded["legacyField"] as? String=="keep me" && (loaded["history"] as? [[String:Any]])?.count==2)
        try store.change{p in var settings=p["settings"] as! [String:Any];settings["saveHistory"]=false;p["settings"]=settings}
        let withheld=try store.transcript("Do not save",duration:0);assert(!withheld.saved)
        let final=try store.load();assert((final["history"] as? [[String:Any]])?.count==2)
        assert(ProfileStore.date("2026-11-23T10:00:00.123Z") != .distantPast)
        print("PASS native profile: existing history, notes, legacy fields, formatting, versions, and private dictation preserved.")
    }
}
