import Foundation

/// The debugger of a host (STalkKit's debugger window, or a scripted test delegate).
/// Without one (`STInterpreter.debugDelegate == nil`) nothing in Debugger*.swift has any effect.
public protocol STDebugDelegate: AnyObject {
    /// Evaluation stopped. Returns only when the user has chosen a command (synchronous, main thread).
    /// Other evaluations may run (nested) before it returns; their errors can pause again (nested pause).
    func interpreter(_ I: STInterpreter, pausedWith pause: STPause) -> STDebugCommand
    /// A reason why the host cannot pause now (modal session, drawing, quitting), or nil.
    func interpreterCannotPause(_ I: STInterpreter) -> String?
}

public extension STDebugDelegate {
    func interpreterCannotPause(_ I: STInterpreter) -> String? { nil }
}

/// The answer of the debugger to a pause.
public enum STDebugCommand {
    /// Error: let it propagate (same result as without a debugger). halt / step / interrupt: continue.
    case proceed
    /// Continue (for an error the same as proceed).
    case resume
    case stepInto, stepOver, stepOut
    /// Start the frame again from its first statement (a method is looked up again, so a redefinition is used);
    /// with `thenStep` it stops at that first statement.
    case restart(STDebugFrame, thenStep: Bool = false)
    /// Make the frame answer the value; its caller continues.
    case returnValue(STDebugFrame, AnyObject?)
    /// Unwind everything without reporting an error (`ensure:` blocks run).
    case terminate
}

/// One pause of an evaluation. Valid only until the debugger answers (`isActive`).
public final class STPause {
    public enum Reason {
        case error(STError)
        case halt(String?)
        case interrupt
        case step
    }
    public let reason: Reason
    /// The frames of the paused evaluation, the one that stopped first.
    public let frames: [STDebugFrame]
    /// False for errors: an error cannot be resumed or stepped (restart, return or proceed instead).
    public let canResume: Bool
    /// Nesting level of this pause (1 = the outermost).
    public let level: Int
    public internal(set) var isActive = true

    init(reason: Reason, frames: [STDebugFrame], level: Int) {
        self.reason = reason
        self.frames = frames
        self.level = level
        if case .error = reason { canResume = false } else { canResume = true }
        for f in frames { f.pause = self }
    }

    public var error: STError? { if case .error(let e) = reason { return e }; return nil }

    /// One line for a window title or a log: "MessageNotUnderstood: nil does not understand #foo", "halt", ...
    public var summary: String {
        switch reason {
        case .error(let e): return e.fullDescription
        case .halt(let m): return m.map { "halt: " + $0 } ?? "halt"
        case .interrupt: return "interrupted"
        case .step: return "step"
        }
    }
}

/// A variable shown for a frame.
public struct STDebugVariable {
    public enum Kind { case receiver, argument, temporary, outer, instanceVariable }
    public let name: String
    public let value: AnyObject?
    public let kind: Kind
}

/// One activation of a paused evaluation (method, block or doIt).
public final class STDebugFrame {
    /// "Counter>>increment", "[] in Counter>>foo", "doIt" (or the code name of the tool).
    public let name: String
    public let source: SourceFile
    /// What is executing, as Unicode-scalar offsets in `source`: the statement for a step, otherwise the selector of the send.
    public let offsets: Range<Int>
    public let receiver: AnyObject?
    public let method: STMethod?
    public let isMethod: Bool
    public let isBlock: Bool
    public var isDoIt: Bool { !isMethod && !isBlock }
    /// Index in `STPause.frames`.
    public let index: Int
    let context: STContext
    weak var pause: STPause?
    weak var interpreter: STInterpreter?

    init(_ ctx: STContext, index: Int, statement: Node?, interpreter: STInterpreter) {
        context = ctx
        self.index = index
        self.interpreter = interpreter
        name = ctx.code.name
        source = ctx.code.source
        receiver = ctx.receiver
        method = ctx.method
        isMethod = ctx.method != nil
        isBlock = ctx.isBlockContext
        if let n = statement {
            offsets = n.statementRange
        } else {
            offsets = ctx.pos..<STDebugFrame.tokenEnd(ctx.code.source, ctx.pos)
        }
    }

    /// True while the pause this frame belongs to waits for a command.
    public var isValid: Bool { pause?.isActive ?? false }

    /// `offsets` in UTF-16 units (NSRange for AppKit text views).
    public var range: NSRange {
        let a = source.utf16Offset(offsets.lowerBound)
        return NSRange(location: a, length: source.utf16Offset(offsets.upperBound) - a)
    }

    /// 1-based line of the executing position.
    public var line: Int { source.lineColumn(offsets.lowerBound).line }

    /// End of the selector part (or other token) starting at `pos`.
    static func tokenEnd(_ src: SourceFile, _ pos: Int) -> Int {
        let chars = src.chars
        guard pos < chars.count else { return pos }
        var e = pos
        if Lexer.isLetter(chars[e]) {
            while e < chars.count, Lexer.isLetter(chars[e]) || Lexer.isDigit(chars[e]) { e += 1 }
            if e < chars.count, chars[e] == ":" { e += 1 }
        } else if Lexer.isBinaryChar(chars[e]) {
            while e < chars.count, Lexer.isBinaryChar(chars[e]) { e += 1 }
        } else {
            e += 1
        }
        return e
    }
}
