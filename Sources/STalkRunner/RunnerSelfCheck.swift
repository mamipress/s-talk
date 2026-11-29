import AppKit
import STalkCore

/// `--selfcheck`: after start-up, reports menus, windows and errors on stdout and exits (0 = started cleanly with
/// at least one visible window). A `--script file.st` has been evaluated before; `--selfcheck-shots dir` renders
/// each window to a PNG. Used by the packaging checks; no alerts are shown in this mode.
@MainActor
enum RunnerSelfCheck {
    static func out(_ s: String) { FileHandle.standardOutput.write(("selfcheck: " + s + "\n").data(using: .utf8)!) }

    static func start(_ d: RunnerDelegate) {
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 60)
            FileHandle.standardOutput.write("selfcheck: FAIL watchdog timeout\n".data(using: .utf8)!)
            exit(3)
        }
        Timer.scheduledTimer(withTimeInterval: 0.8, repeats: false) { _ in MainActor.assumeIsolated { run(d) } }
    }

    static func run(_ d: RunnerDelegate) {
        var failed = d.scriptFailed
        out("app=\(d.options.appName) bundled=\(STAppEnvironment.isBundledApp) project=\(STAppEnvironment.resourcePath ?? "-")")
        out("bundle-id=\(Bundle.main.bundleIdentifier ?? "-") support-name=\(STAppEnvironment.effectiveSupportName)")
        if let r = d.scriptResult { out("script=\(r)") }
        let menus = (NSApp.mainMenu?.items ?? []).map { $0.submenu?.title ?? $0.title }
        out("menus=\(menus.joined(separator: "|"))")
        // Titled windows only (AppKit keeps small untitled helper windows, e.g. for input methods).
        let windows = NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
        for (n, w) in windows.enumerated() {
            out("window=\"\(w.title)\" size=\(Int(w.frame.width))x\(Int(w.frame.height)) delegate=\(w.delegate.map { String(describing: type(of: $0)) } ?? "-")")
            if let dir = d.options.selfCheckShots { shoot(w, to: dir, index: n) }
        }
        if windows.isEmpty { out("no visible window"); failed = true }
        for r in d.errors.reports { out("error: \(r)") }
        out("errors=\(d.errors.count)")
        if d.errors.count > 0 { failed = true }
        out(failed ? "FAIL" : "OK")
        exit(failed ? 1 : 0)
    }

    /// Renders the window with its title bar (in-process; needs no screen-recording permission).
    static func shoot(_ w: NSWindow, to dir: String, index: Int) {
        guard let frameView = w.contentView?.superview else { return }
        w.displayIfNeeded()
        guard let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return }
        frameView.cacheDisplay(in: frameView.bounds, to: rep)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent("window-\(index).png")
        if let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: URL(fileURLWithPath: path))) != nil {
            out("shot=\(path)")
        }
    }
}
