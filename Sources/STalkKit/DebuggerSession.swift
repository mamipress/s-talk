import AppKit
import STalkCore

/// The IDE's debugger (STDebugDelegate). A pause shows a debugger window and runs a nested event loop until the
/// user chooses a command; the rest of the app (workspaces, editors, the user's windows) keeps working meanwhile.
/// Pauses nest: the newest window must be finished first (the older ones are disabled).
public final class STDebuggerSession: STDebugDelegate {
    private unowned let stalk: STalk
    /// Tests: answers pauses without showing a window.
    public var scriptedCommands: ((STPause) -> STDebugCommand)?
    /// Tests: called inside the nested event loop right after a debugger window appeared.
    public var onPause: (@MainActor (DebuggerWindowController) -> Void)?
    /// Open debugger windows, the newest last.
    public private(set) var windows: [DebuggerWindowController] = []
    /// Reasons pauses were refused (most recent last; for tests and diagnostics).
    public private(set) var refusals: [String] = []
    private var quitting = false

    init(stalk: STalk) { self.stalk = stalk }

    public var isPaused: Bool { !windows.isEmpty }

    public func interpreter(_ I: STInterpreter, pausedWith pause: STPause) -> STDebugCommand {
        MainActor.assumeIsolated { paused(pause) }
    }

    public func interpreterCannotPause(_ I: STInterpreter) -> String? {
        let why = MainActor.assumeIsolated { cannotPause() }
        if let w = why { refusals.append(w) }
        return why
    }

    @MainActor
    private func cannotPause() -> String? {
        if quitting { return "the application is quitting" }
        if NSApp.modalWindow != nil { return "a modal window is open" }
        // Inside drawRect: (or another lockFocus) the window is mid-display: a nested event loop could redraw it.
        if NSView.focusView != nil { return "a view is drawing" }
        return nil
    }

    @MainActor
    private func paused(_ pause: STPause) -> STDebugCommand {
        if let s = scriptedCommands { return s(pause) }
        let wc = DebuggerWindowController(session: self, pause: pause)
        windows.last?.superseded = true
        windows.append(wc)
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        onPause?(wc)
        while wc.command == nil {
            autoreleasepool {
                if let e = NSApp.nextEvent(matching: .any, until: .distantFuture, inMode: .default, dequeue: true) { NSApp.sendEvent(e) }
            }
        }
        let command = wc.command!
        windows.removeAll { $0 === wc }
        wc.closeAfterCommand()
        windows.last?.superseded = false
        if quitting {
            if let next = windows.last {
                next.finish(.terminate)
            } else {
                DispatchQueue.main.async {
                    NSApp.terminate(nil)
                    // Still running: the termination was cancelled (e.g. unsaved changes); the debugger works again.
                    self.quitting = false
                }
            }
        }
        return command
    }

    /// Wakes the nested event loop after a command was chosen outside an event (timers, tests).
    @MainActor
    func wake() {
        if let e = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    /// Terminates every paused evaluation (newest first) and quits when they have unwound.
    @MainActor
    func terminateAllThenQuit() {
        quitting = true
        windows.last?.finish(.terminate)
    }
}
