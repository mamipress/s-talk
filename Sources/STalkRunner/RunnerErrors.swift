import AppKit
import STalkCore

/// Error reporting for end users: every error goes to stderr and `~/Library/Logs/<app>.log`; run-time errors
/// in callbacks also raise an alert (one at a time, can be silenced for the session).
@MainActor
final class RunnerErrors {
    let appName: String
    /// No alerts (self-check mode): errors are only logged and counted.
    var quiet = false
    private(set) var count = 0
    private(set) var reports: [String] = []
    private var alertShowing = false
    private var silenced = false

    init(appName: String) { self.appName = appName }

    var logPath: String {
        let logs = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs")
        return logs.appendingPathComponent(appName + ".log").path
    }

    func log(_ text: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        FileHandle.standardError.write(line.data(using: .utf8)!)
        guard !quiet, let data = line.data(using: .utf8) else { return }
        let path = logPath
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: path) { fm.createFile(atPath: path, contents: nil) }
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(data)
            h.closeFile()
        }
    }

    /// An error caught at a callback boundary (button action, delegate method, timer…).
    func callbackError(_ e: STError) {
        count += 1
        reports.append(e.report)
        log("error: " + e.report)
        if quiet || silenced || alertShowing { return }
        alertShowing = true
        // Not inside the failing callback's frames: show the alert from the run loop.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.showAlert(e) } }
    }

    private func showAlert(_ e: STError) {
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = "An error occurred in \(appName)."
        a.informativeText = RunnerErrors.clip(e.report) + "\n\nDetails are in \((logPath as NSString).abbreviatingWithTildeInPath)."
        a.addButton(withTitle: "Continue")
        a.addButton(withTitle: "Quit")
        a.showsSuppressionButton = true
        a.suppressionButton?.title = "Do not show errors again until \(appName) is restarted"
        let answer = a.runModal()
        silenced = a.suppressionButton?.state == .on
        alertShowing = false
        if answer == .alertSecondButtonReturn { NSApp.terminate(nil) }
    }

    /// The application cannot start: explain and quit.
    func startupFailure(_ title: String, _ detail: String) -> Never {
        count += 1
        reports.append(detail)
        log("start-up error: \(title)\n\(detail)")
        if quiet { FileHandle.standardOutput.write("selfcheck: FAIL start-up error\n".data(using: .utf8)!) }
        if !quiet {
            NSApp.activate(ignoringOtherApps: true)
            let a = NSAlert()
            a.alertStyle = .critical
            a.messageText = title
            a.informativeText = RunnerErrors.clip(detail)
            a.addButton(withTitle: "Quit")
            a.runModal()
        }
        exit(1)
    }

    static func clip(_ s: String, _ limit: Int = 1200) -> String { s.count > limit ? String(s.prefix(limit)) + "…" : s }
}
