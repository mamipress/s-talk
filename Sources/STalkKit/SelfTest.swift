import AppKit

/// Scripted GUI selftests: run scenarios on real windows, assert, write PNG snapshots, then exit.
///
///     swift run STalkApp --selftest all|<name>
///
/// Prints one PASS/FAIL line per check and a summary line; exits 0 only if every check passed.
@MainActor
public final class STSelfTest {
    public typealias Body = (STSelfTest) throws -> Void
    public struct Scenario {
        public let name: String
        public let body: Body
        public init(_ name: String, _ body: @escaping Body) { self.name = name; self.body = body }
    }

    private let scenarios: [Scenario]
    private var current = ""
    private var failedChecks = 0, passedChecks = 0
    private var failedScenarios: [String] = []
    private var skippedScenarios: [String] = []
    private var skipReason: String?
    public let shotsDirectory: URL
    /// Extra cleanup after each scenario (e.g. closing windows of loaded UIs).
    public var afterEach: (() -> Void)?

    public init(_ scenarios: [Scenario]) {
        self.scenarios = scenarios
        shotsDirectory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".bridge/shots")
    }

    /// The selftest name given after `--selftest`, if any.
    public static func requested(_ args: [String] = CommandLine.arguments) -> String? {
        guard let i = args.firstIndex(of: "--selftest") else { return nil }
        return i + 1 < args.count ? args[i + 1] : "all"
    }

    /// Runs the matching scenarios on the next run-loop turn and terminates the process.
    /// A watchdog thread ends the process if a scenario hangs.
    public func start(_ which: String, timeout: TimeInterval = 140) {
        let deadline = timeout
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: deadline)
            FileHandle.standardOutput.write("FAIL selftest: watchdog timeout after \(Int(deadline))s\n".data(using: .utf8)!)
            exit(3)
        }
        // Started from a timer, not a main-queue block: nested run-loop pumping inside a main-queue block
        // would never drain other main-queue work (background loading, coalesced highlighting).
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: false) { _ in MainActor.assumeIsolated { self.runAll(which) } }
    }

    private func runAll(_ which: String) {
        try? FileManager.default.createDirectory(at: shotsDirectory, withIntermediateDirectories: true)
        let chosen = which == "all" ? scenarios : scenarios.filter { $0.name == which || $0.name.hasPrefix(which + "-") || $0.name.hasPrefix(which) }
        if chosen.isEmpty {
            log("FAIL selftest: no scenario named '\(which)' (have: \(scenarios.map { $0.name }.joined(separator: ", ")))")
            exit(2)
        }
        NSApplication.shared.activate(ignoringOtherApps: true)
        pump(0.3)
        for s in chosen {
            current = s.name
            skipReason = nil
            let before = failedChecks, passedBefore = passedChecks
            do { try s.body(self) } catch { fail("scenario threw: \(error)") }
            closeToolWindows()
            afterEach?()
            pump(0.1)
            if failedChecks > before {
                failedScenarios.append(s.name)
                log("FAIL scenario \(s.name)")
            } else if let r = skipReason, passedChecks == passedBefore {
                // Nothing was verified: not a pass.
                skippedScenarios.append(s.name)
                log("SKIP scenario \(s.name): \(r)")
            } else {
                log("PASS scenario \(s.name)")
            }
        }
        let ran = chosen.count - skippedScenarios.count
        let ok = ran - failedScenarios.count
        log("selftest: \(ok)/\(ran) scenarios passed, \(skippedScenarios.count) skipped, \(passedChecks) checks passed, \(failedChecks) failed" +
            (failedScenarios.isEmpty ? "" : " (failed: \(failedScenarios.joined(separator: ", ")))") +
            (skippedScenarios.isEmpty ? "" : " (skipped: \(skippedScenarios.joined(separator: ", ")))"))
        exit(failedChecks == 0 ? 0 : 1)
    }

    // MARK: helpers for scenarios

    /// Marks the running scenario as skipped (reported as SKIP, not PASS, when it made no passing check).
    public func skip(_ reason: String) {
        skipReason = reason
        log("  SKIP \(current): \(reason)")
    }

    public func log(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }

    public func check(_ ok: Bool, _ what: String, _ detail: @autoclosure () -> String = "") {
        if ok { passedChecks += 1; log("  PASS \(current): \(what)") } else { fail(what + { let d = detail(); return d.isEmpty ? "" : " — " + d }()) }
    }

    public func fail(_ what: String) {
        failedChecks += 1
        log("  FAIL \(current): \(what)")
    }

    /// Runs the main run loop for a while (layout, display, async work).
    public func pump(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
    }

    /// Pumps until the condition holds or the timeout passes.
    @discardableResult
    public func wait(_ timeout: TimeInterval, until cond: () -> Bool) -> Bool {
        let end = Date(timeIntervalSinceNow: timeout)
        while !cond() {
            if Date() > end { return false }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return true
    }

    /// Writes `<name>.png` (current appearance) and `<name>-dark.png` of a window's content view.
    public func snapshot(_ window: NSWindow?, _ name: String) {
        guard let w = window, let view = w.contentView else { fail("snapshot \(name): no window"); return }
        let original = w.appearance
        for (suffix, appearance) in [("", NSAppearance(named: .aqua)), ("-dark", NSAppearance(named: .darkAqua))] {
            w.appearance = appearance
            view.needsDisplay = true
            view.layoutSubtreeIfNeeded()
            w.displayIfNeeded()
            pump(0.05)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds), let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
                fail("snapshot \(name): no bitmap"); continue
            }
            // Window background first (content views are often not opaque), then the view hierarchy.
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ctx
            w.effectiveAppearance.performAsCurrentDrawingAppearance {
                w.backgroundColor.setFill()
                NSRect(origin: .zero, size: rep.size).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            view.displayIgnoringOpacity(view.bounds, in: ctx)
            let url = shotsDirectory.appendingPathComponent(name + suffix + ".png")
            if let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil {
                log("  shot \(url.path) (\(Int(view.bounds.width))x\(Int(view.bounds.height)))")
            } else {
                fail("snapshot \(name): could not write \(url.path)")
            }
        }
        w.appearance = original
    }

    /// Closes all s-talk tool windows opened by a scenario.
    public func closeToolWindows() {
        for wc in STalk.shared.toolWindowControllers { wc.window?.close() }
    }
}
