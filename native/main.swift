import AppKit
let app = NSApplication.shared
let host = Host()
app.setActivationPolicy(.regular)
app.delegate = host
app.run()
