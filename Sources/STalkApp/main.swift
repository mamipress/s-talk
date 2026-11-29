import AppKit

// s-talk IDE. `swift run STalkApp` opens a workspace; `swift run STalkApp --selftest <name|all>` runs the GUI selftests.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
