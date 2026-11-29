import AppKit

// STalkRunner: the runtime of an application made with s-talk (no IDE, no UI builder).
// Packaging/make-app.sh copies this executable and a project directory into an .app bundle; at launch the
// project in Contents/Resources/Project is loaded like `sys fileInDirectory:`.
// For development: `STalkRunner --project <dir> [--selfcheck]`.
MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = RunnerDelegate(options: RunnerOptions())
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
