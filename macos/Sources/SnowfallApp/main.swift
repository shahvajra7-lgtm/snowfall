import AppKit

@MainActor
private func launchSnowfall() {
    let app = NSApplication.shared
    let delegate = SnowfallAppDelegate()
    app.delegate = delegate
    app.run()
}

launchSnowfall()
