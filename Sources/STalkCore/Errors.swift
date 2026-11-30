import Foundation

/// Root of everything Smalltalk can signal (`Exception` in the ObjC runtime and in Smalltalk).
/// Runtime errors derive from `STRuntimeError` (`Error`); `STInterrupted` (`Interrupted`) is outside `Error`
/// so that `on: Error do:` does not swallow a user interrupt.
@objc(Exception) open class STError: NSObject, Error {
    @objc public var messageText: String?
    /// Smalltalk backtrace, innermost frame first.
    public var backtrace: [String] = []
    /// Source positions of the backtrace frames, innermost first (for IDEs to select the offending code).
    public var frames: [STFrame] = []
    /// Original NSException / NSError, if any.
    @objc public var exception: NSException?
    @objc public var nsError: NSError?
    var handlerToken: HandlerToken?
    /// Debugger command carried by the error while it unwinds (restart / return / terminate; nil = propagate).
    var debugUnwind: Unwind?
    /// True once the debugger paused for this error (one pause per error).
    var debugPaused = false

    public required override init() { super.init() }

    public var errorClassName: String { NSStringFromClass(object_getClass(self) ?? type(of: self)) }
    open var defaultMessageText: String? { nil }
    public var effectiveMessageText: String { messageText ?? defaultMessageText ?? errorClassName }
    /// "Class: message" — used for printing and for golden `=> error:` matching.
    public var fullDescription: String { "\(errorClassName): \(effectiveMessageText)" }
    open override var description: String { fullDescription }

    /// Multi-line report with backtrace, as printed by the CLI.
    public var report: String {
        var s = fullDescription
        for line in backtrace { s += "\n  " + line }
        return s
    }
}

/// `Error`: base class of all runtime errors.
@objc(Error) open class STRuntimeError: STError {}

/// Raised when the user interrupts an evaluation (⌘. in the IDE, or `STInterpreter.requestInterrupt()`).
@objc(Interrupted) public final class STInterrupted: STError {
    public override var defaultMessageText: String? { "evaluation interrupted" }
}

/// Thrown out of a top-level evaluation (`run`, `evaluate`, `fileIn`, host-level `send`) when the user terminated a
/// paused evaluation in the debugger. Deliberately not an `STError`: tools that catch `STError` to report it skip it,
/// and `on:do:` cannot catch it.
public struct STTerminated: Error, CustomStringConvertible {
    public init() {}
    public var description: String { "evaluation terminated in the debugger" }
}

@objc(ZeroDivide) public final class STZeroDivide: STRuntimeError {
    public override var defaultMessageText: String? { "division by zero" }
}
@objc(MessageNotUnderstood) public final class STMessageNotUnderstood: STRuntimeError {}
@objc(SyntaxError) public class STSyntaxError: STRuntimeError {
    public var line = 0, column = 0
    /// Path (or name) of the file, when the source came from a file.
    public var file: String?
    /// True when the input ended prematurely (REPL keeps reading).
    public var incomplete = false
}
/// Two files of one load group define the same class or method (STAGE7-PACKAGES-DESIGN 8).
/// `file`/`line`/`column` locate the second (later or newly loaded) definition, `first*` the other one.
@objc(NameCollision) public final class STNameCollision: STSyntaxError {
    public var firstFile = "", firstLine = 0, firstColumn = 0
    /// The colliding name: `Helper`, `NSString>>shout`, `NSString class>>hello`.
    public var name = ""
    /// Further collisions reported by the same error (`fileInDirectory:`, a reload with several clashes).
    public var others: [STNameCollision] = []
}
@objc(ObjCException) public final class STObjCException: STRuntimeError {}
@objc(CocoaError) public final class STCocoaError: STRuntimeError {}
@objc(TypeMismatch) public final class STTypeMismatch: STRuntimeError {}
@objc(IndexOutOfBounds) public final class STIndexOutOfBounds: STRuntimeError {}
@objc(KeyNotFound) public final class STKeyNotFound: STRuntimeError {}
@objc(BlockCannotReturn) public final class STBlockCannotReturn: STRuntimeError {}

/// One backtrace frame: code name, source and Unicode-scalar offset of the node being evaluated.
public struct STFrame {
    public let name: String
    public let source: SourceFile
    public let offset: Int
}

final class HandlerToken {}

/// Non-error control flow carried by Swift `throw`.
enum Unwind: Error {
    case nonLocalReturn(AnyObject?, STContext)
    case handlerReturn(AnyObject?, HandlerToken)
    case retry(HandlerToken)
    /// Debugger: start the activation of this context again (then stop at its first statement if `thenStep`).
    case restartFrame(STContext, thenStep: Bool)
    /// Debugger: make the activation of this context answer the value.
    case returnFromFrame(AnyObject?, STContext)
    /// Debugger: unwind everything without reporting an error.
    case terminate
}

func syntaxError(_ msg: String, line: Int, column: Int, incomplete: Bool = false, file: String? = nil) -> STSyntaxError {
    let e = STSyntaxError()
    e.messageText = (file.map { ($0 as NSString).lastPathComponent + " " } ?? "") + "line \(line), column \(column): \(msg)"
    e.line = line; e.column = column; e.incomplete = incomplete; e.file = file
    return e
}
