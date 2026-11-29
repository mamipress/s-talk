import AppKit

/// Launch options: Info.plist keys written by make-app.sh, command-line switches, and the hidden developer switch.
struct RunnerOptions {
    /// Display name (menus, alerts, log file).
    var appName: String
    /// Project directory to load; nil when there is none (reported at start-up).
    var projectDirectory: String?
    /// True when the project comes from the application bundle.
    var bundled = false
    var quitWhenLastWindowCloses = true
    /// Workspace / Transcript / Class Browser menu (⌥ at launch, `defaults write <id> STalkDeveloper -bool YES`, --developer).
    var developer = false
    /// Report windows and errors on stdout and exit (automated verification).
    var selfCheck = false
    /// A file evaluated after start-up (`--script file.st`; for automated checks).
    var script: String?
    /// Directory for PNG renderings of the open windows in self-check mode.
    var selfCheckShots: String?

    init(arguments: [String] = CommandLine.arguments, bundle: Bundle = .main) {
        let info = bundle.infoDictionary ?? [:]
        appName = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String) ?? ProcessInfo.processInfo.processName
        if let q = info["STalkQuitWhenLastWindowCloses"] as? Bool { quitWhenLastWindowCloses = q }
        // Xcode can only substitute build settings into strings (Packaging/Xcode/App-Info.plist).
        if let q = info["STalkQuitWhenLastWindowCloses"] as? String { quitWhenLastWindowCloses = ["true", "yes", "1"].contains(q.lowercased()) }
        if let res = bundle.resourcePath, bundle.bundlePath.hasSuffix(".app") {
            let dir = (res as NSString).appendingPathComponent((info["STalkProject"] as? String) ?? "Project")
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue { projectDirectory = dir; bundled = true }
        }
        developer = UserDefaults.standard.bool(forKey: "STalkDeveloper") || NSEvent.modifierFlags.contains(.option)
        var i = 1
        func value() -> String? { i += 1; return i < arguments.count ? arguments[i] : nil }
        while i < arguments.count {
            switch arguments[i] {
            case "--project":
                if let p = value() {
                    projectDirectory = URL(fileURLWithPath: p).standardizedFileURL.path
                    bundled = false
                }
            case "--developer": developer = true
            case "--selfcheck": selfCheck = true
            case "--script": script = value()
            case "--selfcheck-shots": selfCheckShots = value()
            default: break
            }
            i += 1
        }
    }
}
