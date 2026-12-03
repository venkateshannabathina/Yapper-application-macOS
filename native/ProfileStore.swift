import Foundation
import Darwin

/// The original version-1 JSON is retained, including fields the new UI does not expose.
struct DiskState {
    let folder: URL
    var file: URL { folder.appendingPathComponent("profile.json") }
    func read() throws -> String? {
        do { return try String(contentsOf: file, encoding: .utf8) }
        catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError { return nil }
    }
    /// `data` must be a version-1 profile whose revision is `revision + 1` (ProfileStore.change builds it).
    func write(_ data: Data, replacing revision: Int) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let lock = open(folder.appendingPathComponent("profile.lock").path, O_CREAT | O_RDWR, 0o600)
        guard lock >= 0 else { throw CocoaError(.fileWriteNoPermission) }
        defer { close(lock) }
        guard flock(lock, LOCK_EX) == 0 else { throw CocoaError(.fileLocking) }
        defer { flock(lock, LOCK_UN) }
        let current: Int
        if let old = try read() {
            guard let data = try JSONSerialization.jsonObject(with: Data(old.utf8)) as? [String:Any], let r = data["revision"] as? Int else { throw CocoaError(.fileReadCorruptFile) }
            current = r
        } else { current = 0 }
        guard current == revision else { throw NSError(domain:"FlowDesk", code:1, userInfo:[NSLocalizedDescriptionKey:"The profile changed in another window. Try again."]) }
        try data.write(to: file, options: .atomic)
    }
}

struct ProfileStore {
    let disk: DiskState
    static var initial: [String:Any] { ["version":1,"revision":0,"setup":2,"settings":["name":"","locale":"en-US","showBar":true,"saveHistory":true,"style":"formal","functionKey":false],"history":[],"dictionary":[],"snippets":[],"notes":[]] }
    func load() throws -> [String:Any] {
        guard let raw = try disk.read() else { return Self.initial }
        guard let profile = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String:Any],
              profile["version"] as? Int == 1, let r = profile["revision"] as? Int, r >= 0,
              profile["settings"] is [String:Any], ["history","notes","dictionary","snippets"].allSatisfy({profile[$0] is [[String:Any]]}) else { throw CocoaError(.fileReadCorruptFile) }
        return profile
    }
    @discardableResult func change(_ update: (inout [String:Any])->Void) throws -> [String:Any] {
        var p = try load(); let revision = p["revision"] as? Int ?? 0
        update(&p); p["revision"] = revision + 1
        guard p["version"] as? Int == 1 else { throw CocoaError(.fileWriteUnknown) }
        try disk.write(try JSONSerialization.data(withJSONObject:p),replacing:revision)
        return p
    }
    func initialize() throws { if try disk.read() == nil { try change{_ in} } }
    // Created once: building an ISO8601DateFormatter costs far more than using one.
    private static let plainDates = ISO8601DateFormatter()
    private static let fractionalDates: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    static func stamp() -> String { plainDates.string(from:Date()) }
    static func date(_ value: String) -> Date {
        fractionalDates.date(from:value) ?? plainDates.date(from:value) ?? Date.distantPast
    }

    /// Formats and (if history is on) saves a transcript. `profile` is the profile as now stored,
    /// so callers can refresh without reading the file again.
    /// `extra` adds fields to the saved entry (e.g. the agent a request was sent to).
    func transcript(_ raw: String, duration: Int, extra: [String:Any] = [:]) throws -> (text:String,saved:Bool,profile:[String:Any]) {
        var p = try load(); let revision = p["revision"] as? Int ?? 0
        let text = TranscriptProcessor.format(raw,profile:p)
        guard !text.isEmpty, (p["settings"] as? [String:Any])?["saveHistory"] as? Bool == true else { return (text,false,p) }
        var h=p["history"] as? [[String:Any]] ?? []
        h.insert(extra.merging(["id":UUID().uuidString,"text":text,"createdAt":Self.stamp(),"durationMs":max(0,duration)]) { $1 },at:0)
        p["history"]=h; p["revision"]=revision + 1
        try disk.write(try JSONSerialization.data(withJSONObject:p),replacing:revision)
        return (text,true,p)
    }

    /// Attaches an agent's reply to the history entry it answers. False if no entry has that id.
    @discardableResult func attachReply(_ reply: [String:Any], to requestID: String) throws -> Bool {
        guard try load()["history"].flatMap({ $0 as? [[String:Any]] })?.contains(where: { $0["requestID"] as? String == requestID }) == true else { return false }
        try change { p in
            var h = p["history"] as? [[String:Any]] ?? []
            if let i = h.firstIndex(where: { $0["requestID"] as? String == requestID }) { h[i]["reply"] = reply }
            p["history"] = h
        }
        return true
    }

    func saveNote(id:String,title:String,body:String,createdAt:String,kind:String="typed") throws {
        let p=try load(); let existing=(p["notes"] as? [[String:Any]] ?? []).first { $0["id"] as? String == id }
        if existing == nil && title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && body.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty { return }
        if existing?["title"] as? String == title && existing?["body"] as? String == body { return }
        try change { p in
            var notes=p["notes"] as? [[String:Any]] ?? []
            let i=notes.firstIndex { $0["id"] as? String == id }
            var note=i.map { notes[$0] } ?? ["id":id,"createdAt":createdAt,"pinned":false]
            var versions=note["versions"] as? [[String:Any]] ?? []
            if versions.isEmpty, i != nil { versions.append(["title":note["title"] as? String ?? "","body":note["body"] as? String ?? "","at":note["updatedAt"] as? String ?? createdAt,"kind":"created"]) }
            let stamp=Self.stamp()
            if let last=versions.last, last["kind"] as? String == kind, kind != "restored", let at=last["at"] as? String, Date().timeIntervalSince(Self.date(at))<600 { versions.removeLast() }
            versions.append(["title":title,"body":body,"at":stamp,"kind":versions.isEmpty ? "created":kind])
            if versions.count>50 { versions=[versions[0]]+versions.suffix(49) }
            note["title"]=title;note["body"]=body;note["updatedAt"]=stamp;note["versions"]=versions
            if let i { notes[i]=note } else { notes.insert(note,at:0) };p["notes"]=notes
        }
    }
}
