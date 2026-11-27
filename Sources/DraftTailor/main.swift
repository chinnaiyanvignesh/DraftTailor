import AppKit
import DraftTailorCore

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = DraftTailorController()
    app.delegate = delegate
    app.run()
}
