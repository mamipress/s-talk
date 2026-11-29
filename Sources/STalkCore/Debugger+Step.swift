import Foundation

extension STInterpreter {
    /// Statement boundary hook (only called while `debugStepping`): throws an unwind deferred from a callback
    /// boundary, or pauses when the step mode says so (4.5).
    func debugStatement(_ n: Node, _ ctx: STContext) throws {
        if let u = debug.deferredUnwind {
            debug.deferredUnwind = nil
            updateStepping()
            switch u {
            case .restartFrame(let c, _), .returnFromFrame(_, let c):
                if isOnStack(c) { throw u }
                warningHandler("the frame chosen in the debugger is no longer active; the command was ignored")
            default:
                throw u
            }
        }
        guard let mode = debug.stepMode, debug.suppress == 0 else { return }
        switch mode {
        case .into: break
        case .over(let c): if c !== ctx && c.alive { return }
        case .out(let d): if depth >= d { return }
        }
        debug.stepMode = nil
        updateStepping()
        ctx.pos = n.start
        if case .unwind(let u) = debugPause(.step, statement: n) { throw u }
    }
}
