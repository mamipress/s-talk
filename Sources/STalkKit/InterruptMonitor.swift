import AppKit
import STalkCore

/// ⌘. while Smalltalk code runs on the main thread. The interpreter calls `check()` about every 50 ms;
/// it looks only at key-down events and dequeues only a ⌘. key-down (other events stay queued).
@MainActor
enum InterruptMonitor {
    /// The event-tracking mode (as menus and drag loops use): it brings window-server and posted events into the
    /// queue without firing default-mode timers. Common-mode sources (e.g. the main dispatch queue) can still run.
    static let mode = RunLoop.Mode.eventTracking
    static let periodKeyCode: UInt16 = 47   // kVK_ANSI_Period

    static func isCommandPeriod(_ e: NSEvent) -> Bool {
        e.type == .keyDown && e.modifierFlags.intersection(.deviceIndependentFlagsMask).contains(.command)
            && (e.charactersIgnoringModifiers == "." || e.keyCode == periodKeyCode)
    }

    static func check() -> Bool {
        let app = NSApplication.shared
        guard let first = app.nextEvent(matching: .keyDown, until: .distantPast, inMode: mode, dequeue: false) else { return physicalCheck() }
        if isCommandPeriod(first) {
            _ = app.nextEvent(matching: .keyDown, until: .distantPast, inMode: mode, dequeue: true)
            return true
        }
        // Keys typed ahead: look behind them, then put them back in front of the queue in their original order.
        var held: [NSEvent] = []
        var found = false
        while held.count < 64, let e = app.nextEvent(matching: .keyDown, until: .distantPast, inMode: mode, dequeue: true) {
            if isCommandPeriod(e) { found = true; break }
            held.append(e)
        }
        for e in held.reversed() { app.postEvent(e, atStart: true) }
        return found || physicalCheck()
    }

    private static func physicalCheck() -> Bool {
        // A ⌘. typed behind other queued keys, or not yet delivered to the queue: the physical key state.
        if NSEvent.modifierFlags.contains(.command) && CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(periodKeyCode)) {
            return true
        }
        return false
    }

    static func install(_ I: STInterpreter) {
        I.interruptPoll = { MainActor.assumeIsolated { InterruptMonitor.check() } }
    }
}
