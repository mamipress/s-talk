import Foundation
import STShim

/// Debugger state of an interpreter. While paused it is saved and replaced by a fresh one (a new top level).
struct DebugState {
    enum StepMode {
        case into
        /// Stop at the next statement of this frame, or anywhere once it has ended.
        case over(STContext)
        /// Stop at the next statement shallower than this activation depth.
        case out(Int)
    }
    /// `depth` when the current top level began (non-zero while paused: the native stack is shared).
    var depthBase = 0
    /// Nesting of `withoutDebugger`.
    var suppress = 0
    var stepMode: StepMode?
    /// A debugger unwind caught at a callback boundary without an enclosing foreign call; thrown at the next statement.
    var deferredUnwind: Unwind?
    /// True once a debugger unwind was issued in this top level (lets activations skip the check otherwise).
    var unwindIssued = false
    /// The debugger was attached while this top level ran: the handler stack lacks the active `on:do:` blocks.
    var handlersIncomplete = false
}

/// Result of a pause for the code that paused.
enum DebugOutcome {
    case proceed
    case resume
    case unwind(Unwind)
}

enum DebugFrameAction {
    case none
    case restart
    case returnValue(AnyObject?)
}

extension Unwind {
    var isDebuggerUnwind: Bool {
        switch self {
        case .restartFrame, .returnFromFrame, .terminate: return true
        default: return false
        }
    }
}

extension STInterpreter {
    /// Maximum nesting of pauses (a pause inside an evaluation done while paused, ...).
    static let maxPauseDepth = 8

    /// Runs `body` without pausing for errors, `halt`, interrupts or steps (nestable). For Swift code that
    /// catches and discards Smalltalk errors (safe printing, tool displays).
    public func withoutDebugger<T>(_ body: () throws -> T) rethrows -> T {
        debug.suppress += 1
        defer { debug.suppress -= 1 }
        return try body()
    }

    /// Number of pauses currently waiting for a command.
    public var debugPauseDepth: Int { pauseDepth }

    /// True if `error` is the termination of an evaluation from the debugger (tools do not report it).
    public static func isTermination(_ error: Error) -> Bool {
        if error is STTerminated { return true }
        if let e = error as? STError, case .terminate? = e.debugUnwind { return true }
        if let u = error as? Unwind, case .terminate = u { return true }
        return false
    }

    // MARK: pausing

    func updateStepping() { debugStepping = debug.stepMode != nil || debug.deferredUnwind != nil }

    private func cannotPause(_ delegate: STDebugDelegate) -> String? {
        if !st_is_main_thread() { return "not on the main thread" }
        if pauseDepth >= STInterpreter.maxPauseDepth { return "too many nested pauses (\(STInterpreter.maxPauseDepth))" }
        return delegate.interpreterCannotPause(self)
    }

    /// Stops the evaluation and waits for the debugger (4.3): the paused computation keeps its native stack while
    /// the debugger runs a fresh top level; the state is restored before the command is carried out.
    func debugPause(_ reason: STPause.Reason, statement: Node?) -> DebugOutcome {
        guard let delegate = debugDelegate else { return .proceed }
        if let why = cannotPause(delegate) {
            if st_is_main_thread() { transcriptOutput("(debugger not opened: \(why))\n") }
            return .proceed
        }
        let top = current
        var frames: [STDebugFrame] = []
        var c = current
        while let ctx = c {
            frames.append(STDebugFrame(ctx, index: frames.count, statement: frames.isEmpty ? statement : nil, interpreter: self))
            c = ctx.sender
        }
        let pause = STPause(reason: reason, frames: frames, level: pauseDepth + 1)

        let saved = (current: current, handlers: handlerStack, foreign: foreignDepth, pending: pendingUnwind, debug: debug)
        let savedShimForeign = st_foreign_exchange(0)
        current = nil
        handlerStack = []
        foreignDepth = 0
        pendingUnwind = nil
        debug = DebugState()
        debug.depthBase = depth
        updateStepping()
        _ = st_flag_take(interruptFlag)
        pauseDepth += 1

        let command = delegate.interpreter(self, pausedWith: pause)

        pauseDepth -= 1
        pause.isActive = false
        _ = st_foreign_exchange(savedShimForeign)
        current = saved.current
        handlerStack = saved.handlers
        foreignDepth = saved.foreign
        pendingUnwind = saved.pending
        debug = saved.debug
        debug.stepMode = nil
        updateStepping()
        _ = st_flag_take(interruptFlag)
        lastInterruptPoll = DispatchTime.now().uptimeNanoseconds
        return carryOut(command, pause, top: top)
    }

    private func carryOut(_ command: STDebugCommand, _ pause: STPause, top: STContext?) -> DebugOutcome {
        let isError = !pause.canResume
        func unwind(_ u: Unwind) -> DebugOutcome { debug.unwindIssued = true; return .unwind(u) }
        switch command {
        case .proceed:
            // halt / step / interrupt: continue running (2026-11-28: also for interrupts; Terminate stops).
            return isError ? .proceed : .resume
        case .resume: return isError ? .proceed : .resume
        case .stepInto, .stepOver, .stepOut:
            if isError { return .proceed }
            switch command {
            case .stepInto: debug.stepMode = .into
            case .stepOver: debug.stepMode = top.map { .over($0) } ?? .into
            default: debug.stepMode = .out(depth)
            }
            updateStepping()
            return .resume
        case .restart(let f, let thenStep):
            guard f.pause === pause else { return isError ? .proceed : .resume }
            return unwind(.restartFrame(f.context, thenStep: thenStep))
        case .returnValue(let f, let v):
            guard f.pause === pause else { return isError ? .proceed : .resume }
            return unwind(.returnFromFrame(v, f.context))
        case .terminate:
            return unwind(.terminate)
        }
    }

    // MARK: where evaluation stops (4.2)

    /// Called when an error is signalled (before it unwinds). Pauses unless a handler catches it; the command
    /// travels on the error (`debugUnwind`) as the caller throws it.
    func debugErrorSignaled(_ e: STError) {
        guard debugOnError, current != nil, debug.suppress == 0, !debug.handlersIncomplete, !e.debugPaused, e.debugUnwind == nil,
              !(e is STInterrupted), st_is_main_thread(), !isHandled(e) else { return }
        e.debugPaused = true
        if case .unwind(let u) = debugPause(.error(e), statement: nil) { e.debugUnwind = u }
    }

    /// True if an `on:do:` whose protected block is running catches the error (up to a callback boundary).
    private func isHandled(_ e: STError) -> Bool {
        for spec in handlerStack.reversed() {
            guard let s = spec else { return false }
            if let set = s as? STExceptionSet {
                if set.classes.contains(where: { e.isKind(of: $0) }) { return true }
            } else if object_isClass(s), e.isKind(of: asClass(s)) {
                return true
            }
        }
        return false
    }

    /// `halt` / `halt:` / `sys halt`: pauses when a debugger is attached (regardless of debugOnError).
    func debugHalt(_ message: String?) throws {
        guard debugDelegate != nil, current != nil, debug.suppress == 0 else { return }
        if case .unwind(let u) = debugPause(.halt(message), statement: nil) { throw u }
    }

    /// ⌘. while running: pause before `Interrupted` is raised (only when debugging on error).
    func debugInterruptPause() -> DebugOutcome {
        guard debugDelegate != nil, debugOnError, current != nil, debug.suppress == 0 else { return .proceed }
        return debugPause(.interrupt, statement: nil)
    }

    // MARK: carrying out commands (4.4)

    /// What an activation does with something thrown through it: restart or return when a debugger command targets it.
    func debugFrameAction(_ error: Error, _ ctx: STContext) -> DebugFrameAction {
        guard debug.unwindIssued else { return .none }
        let u: Unwind
        if let x = error as? Unwind { u = x } else if let e = error as? STError, let x = e.debugUnwind { u = x } else { return .none }
        switch u {
        case .restartFrame(let c, let thenStep) where c === ctx:
            if thenStep { debug.stepMode = .into; updateStepping() }
            return .restart
        case .returnFromFrame(let v, let c) where c === ctx:
            return .returnValue(v)
        default:
            return .none
        }
    }

    /// A debugger unwind reached `run`. At the top level a termination becomes `STTerminated`, and a restart / return
    /// whose frame is gone is dropped (one line). Nested runs pass it on.
    func debugUnwindReachedRun(_ u: Unwind, top: Bool, error: STError?) throws -> AnyObject? {
        if !top { throw error ?? u }
        if case .terminate = u { throw STTerminated() }
        warningHandler("the frame chosen in the debugger is no longer active; the command was ignored")
        return nil
    }

    /// Callback boundary without an enclosing foreign call: debugger unwinds are not errors to report.
    /// Returns true when handled. If Smalltalk code runs underneath, the unwind is thrown at its next statement.
    func debugCallbackUnwind(_ e: Error) -> Bool {
        if e is STTerminated { return true }
        let u: Unwind
        if let x = e as? Unwind, x.isDebuggerUnwind { u = x } else if let x = (e as? STError)?.debugUnwind { u = x } else { return false }
        if current != nil && st_is_main_thread() {
            debug.deferredUnwind = u
            debug.unwindIssued = true
            updateStepping()
            return true
        }
        if case .terminate = u { return true }
        warningHandler("the frame chosen in the debugger is no longer active; the command was ignored")
        return true
    }

    /// The top-level evaluation ended: step state and pending debugger unwinds end with it.
    func debugTopLevelFinished() {
        guard debugStepping || debug.unwindIssued || debug.handlersIncomplete else { return }
        debug.stepMode = nil
        debug.deferredUnwind = nil
        debug.unwindIssued = false
        debug.handlersIncomplete = false
        updateStepping()
    }

    /// Callback entry: without an enclosing foreign call, errors go to the error handler, so outer handlers
    /// must not count as catching them (a barrier on the handler stack). A callback entered with nothing running
    /// is a top-level evaluation of its own: its end clears step state and deferred unwinds.
    struct CallbackEntry {
        let mark: Int
        let top: Bool
    }

    @inline(__always) func callbackEnter() -> CallbackEntry {
        let top = depth == debug.depthBase
        guard debugAttached else { return CallbackEntry(mark: -1, top: top) }
        let mark = handlerStack.count
        if foreignDepth == 0 { handlerStack.append(nil) }
        return CallbackEntry(mark: mark, top: top)
    }

    @inline(__always) func callbackLeave(_ c: CallbackEntry) {
        if c.mark >= 0 { popHandlers(c.mark) }
        if c.top { debugTopLevelFinished() }
    }

    @inline(__always) func popHandlers(_ mark: Int) {
        if handlerStack.count > mark { handlerStack.removeSubrange(mark...) }
    }

    func debugDelegateChanged() {
        let attached = debugDelegate != nil
        // Attached while code runs: the active on:do: blocks are not on the handler stack, so no error pause can
        // be trusted to be unhandled until this top-level evaluation ends.
        if attached && !debugAttached && depth > debug.depthBase { debug.handlersIncomplete = true }
        debugAttached = attached
    }

    /// Runs an `ensure:` / `ifCurtailed:` block while `error` unwinds. During a debugger unwind (restart, return,
    /// terminate) the unwind has priority: an error the block does not handle itself does not pause, is reported in
    /// one line and is dropped, and the unwind continues.
    func runCleanup(_ block: AnyObject?, _ sel: String, during error: Error) throws {
        guard isDebuggerUnwindInFlight(error) else { _ = try value(of: block, [], sel); return }
        do {
            _ = try withoutDebugger { try value(of: block, [], sel) }
        } catch let e as STError {
            warningHandler("error in an \(sel) block while the debugger unwinds (ignored): \(e.fullDescription)")
        } catch {
            warningHandler("\(sel) block ended abnormally while the debugger unwinds (ignored)")
        }
    }

    func isDebuggerUnwindInFlight(_ error: Error) -> Bool {
        if let u = error as? Unwind { return u.isDebuggerUnwind }
        if let e = error as? STError { return e.debugUnwind != nil }
        return error is STTerminated
    }

    func isOnStack(_ target: STContext) -> Bool {
        var c = current
        while let x = c { if x === target { return true }; c = x.sender }
        return false
    }
}
