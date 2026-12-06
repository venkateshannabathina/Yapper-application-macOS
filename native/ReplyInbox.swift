import Foundation

/// Watches the folder yapper-mcp writes agent reports into and hands each one to `deliver`,
/// which attaches it to the matching dictation. Delivered files are removed; reports that match
/// no dictation (e.g. history was off or cleared) are dropped after a day.
final class ReplyInbox {
    private let folder: URL
    private let deliver: ([String: Any], String) -> Bool
    private var source: DispatchSourceFileSystemObject?

    init(folder: URL, deliver: @escaping ([String: Any], String) -> Bool) {
        self.folder = folder
        self.deliver = deliver
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let fd = open(folder.path, O_EVTONLY)
        if fd >= 0 {
            // Fires when a file is added to the folder; no polling while idle.
            let watch = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: .write, queue: .main)
            watch.setEventHandler { [weak self] in self?.scan() }
            watch.setCancelHandler { close(fd) }
            watch.resume()
            source = watch
        }
        scan()   // reports that arrived while Yapper was closed
    }

    deinit { source?.cancel() }

    /// Also run when Yapper comes to the front: a safety net if a folder event was missed.
    func scan() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file),
                  let reply = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let requestID = reply["requestID"] as? String else { try? FileManager.default.removeItem(at: file); continue }
            if deliver(reply, requestID) { try? FileManager.default.removeItem(at: file); continue }
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(modified) > 86_400 { try? FileManager.default.removeItem(at: file) }
        }
    }
}
