import AppKit
import STalkCore

// STalkRunner: the runtime of an application made with s-talk (no IDE, no UI builder).
// Packaging/make-app.sh copies this executable and a project directory into an .app bundle; at launch the
// project in Contents/Resources/Project is loaded like `sys fileInDirectory:`.
// For development: `STalkRunner --project <dir> [--selfcheck]`.
// Packages in the project's Packages/ folder are loaded first (definitions only; STalkCore).
// Packaging scripts: `STalkRunner --check-packages <dir>` checks stalk.lock against Packages/ and exits (no window).
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--check-packages" {
    let problems = STPackageCheck.problems(root: CommandLine.arguments[2])
    for p in problems { FileHandle.standardError.write("error: \(p)\n".data(using: .utf8)!) }
    exit(problems.isEmpty ? 0 : 1)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = RunnerDelegate(options: RunnerOptions())
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    withExtendedLifetime(delegate) { app.run() }
}
