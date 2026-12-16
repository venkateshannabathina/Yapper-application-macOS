import Foundation

@main struct ProfileCheck {
    static func main() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent("yapper-profile-test-"+UUID().uuidString)
        let store=ProfileStore(disk:DiskState(folder:folder))
        defer {try? FileManager.default.removeItem(at:folder)}
        try store.initialize()
        try store.change{p in
            p["legacyField"]="keep me"
            p["dictionary"]=[["from":"yap per","word":"Yapper"]]
            p["history"]=[["id":"old-history","text":"Existing transcript","createdAt":"2026-11-23T10:00:00.123Z","durationMs":900]]
            p["notes"]=[["id":"old-note","title":"Existing note","body":"Old body","createdAt":"2026-11-23T10:00:00.123Z","updatedAt":"2026-11-23T10:00:00.123Z","pinned":true,"versions":[],"legacyNote":"keep me"]]
        }
        let initial=try store.load();assert((initial["history"] as? [[String:Any]])?.count==1)
        let result=try store.transcript("hello yap per.",duration:1000,session:"s1");assert(result.text=="hello Yapper." && result.saved)
        assert((result.profile["history"] as? [[String:Any]])?.first?["session"] as? String=="s1" && (result.profile["settings"] as? [String:Any])?["currentSession"] as? String=="s1")
        // Yapper no longer edits notes, but notes saved by earlier versions must survive every write.
        let loaded=try store.load();let note=(loaded["notes"] as! [[String:Any]])[0]
        assert(note["pinned"] as? Bool==true && note["legacyNote"] as? String=="keep me" && note["body"] as? String=="Old body")
        assert(loaded["legacyField"] as? String=="keep me" && (loaded["history"] as? [[String:Any]])?.count==2)
        try store.change{p in var settings=p["settings"] as! [String:Any];settings["saveHistory"]=false;p["settings"]=settings}
        let withheld=try store.transcript("Do not save",duration:0,session:"s1");assert(!withheld.saved)
        let final=try store.load();assert((final["history"] as? [[String:Any]])?.count==2)
        assert(ProfileStore.date("2026-11-23T10:00:00.123Z") != .distantPast)
        // Settings read with their defaults, and edits keep the keys they don't touch.
        let blank=ProfileSettings([:])
        assert(blank.locale=="en-US" && !blank.localeChosen && blank.preferredLanguages==["en-US"] && blank.microphoneUID=="")
        assert(blank.showBar && blank.saveHistory && blank.deviceNotices && blank.bluetoothEarbudsEnabled && blank.onboardingVersion==0 && blank.currentSession==nil)
        let chosen=ProfileSettings(["locale":"en-IN","preferredLanguages":["fr-FR"],"showBar":false,"microphoneUID":"mic-1"])
        assert(chosen.localeChosen && chosen.preferredLanguages==["en-IN","fr-FR"] && !chosen.showBar && chosen.microphoneUID=="mic-1")
        var edited:[String:Any]=["settings":["autoSend":false]];edited.editSettings{$0["showBar"]=false}
        let after=ProfileSettings(edited["settings"] as! [String:Any]);assert(!after.showBar && after["autoSend"] as? Bool==false)
        var empty:[String:Any]=[:];empty.editSettings{$0["locale"]="de-DE"};assert(ProfileSettings(empty["settings"] as! [String:Any]).locale=="de-DE")
        print("PASS native profile: existing history, untouched notes, legacy fields, formatting, and private dictation preserved.")
    }
}
