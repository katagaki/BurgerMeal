import AppKit

if let path = Snapshot.value("--snapshot") {
    do { try Snapshot.run(to: path) } catch { print("snapshot failed: \(error)"); exit(1) }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
