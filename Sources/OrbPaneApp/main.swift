import AppKit

MainActor.assumeIsolated {
    let appDelegate = AppDelegate()
    let application = NSApplication.shared
    application.delegate = appDelegate
    // `NSApplication.delegate` is weak: keep the delegate alive for as long as the app runs.
    withExtendedLifetime(appDelegate) {
        application.run()
    }
}
