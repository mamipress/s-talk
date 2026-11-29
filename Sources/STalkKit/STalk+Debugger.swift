import AppKit
import STalkCore

/// Enabling the debugger (STAGE6-DEBUGGER-DESIGN 5.3).
@MainActor
extension STalk {
    static let debugOnErrorKey = "STalkDebugOnError"

    /// The user default "Debug on Error" (true unless turned off in the Smalltalk menu).
    static var debugOnErrorDefault: Bool {
        UserDefaults.standard.object(forKey: debugOnErrorKey) as? Bool ?? true
    }

    /// Whether an app should enable the debugger at launch: not for `--selftest` runs (debugger scenarios enable it
    /// themselves) and not when the environment has `STALK_DEBUGGER=0`.
    public static func debuggerEnabledAtLaunch(arguments: [String] = CommandLine.arguments,
                                               environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
        if arguments.contains("--selftest") { return false }
        if environment["STALK_DEBUGGER"] == "0" { return false }
        return true
    }

    /// True while the debugger is attached to the interpreter.
    public var debuggerEnabled: Bool { debugger != nil && interpreter.debugDelegate === debugger }

    /// Attaches the debugger: unhandled errors (when debugging on error), `halt` and ⌘. open a debugger window.
    @discardableResult
    public func enableDebugger() -> STDebuggerSession? {
        guard debuggerAllowed else { return nil }
        let d = debugger ?? STDebuggerSession(stalk: self)
        debugger = d
        interpreter.debugDelegate = d
        return d
    }

    /// Detaches the debugger (errors are reported as without it; `halt` does nothing).
    public func disableDebugger() {
        if interpreter.debugDelegate === debugger { interpreter.debugDelegate = nil }
    }

    /// "Debug on Error": pause on unhandled errors. Setting it to true attaches the debugger if needed;
    /// with `persist` the choice is remembered (the menu item).
    public var debugOnError: Bool { debuggerEnabled && interpreter.debugOnError }

    public func setDebugOnError(_ on: Bool, persist: Bool) {
        if persist { UserDefaults.standard.set(on, forKey: STalk.debugOnErrorKey) }
        interpreter.debugOnError = on
        if on && !debuggerEnabled { enableDebugger() }
    }

    /// `sys debugOnError: true` without a debugger attached (selftests, STALK_DEBUGGER=0, host apps).
    func attachDebuggerForScript() {
        guard debuggerAllowed else { return }
        enableDebugger()
    }

    /// For `applicationShouldTerminate`: if evaluations are paused, terminates them all, quits once they have
    /// unwound and answers false (the caller cancels this termination request).
    public func debuggerAllowsTermination() -> Bool {
        guard let d = debugger, d.isPaused else { return true }
        d.terminateAllThenQuit()
        return false
    }
}
