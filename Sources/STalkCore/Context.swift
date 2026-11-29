import Foundation

/// Static description of a method / doIt / block for backtraces.
public final class CodeInfo {
    public let name: String
    public let source: SourceFile
    /// Frame slots by name (arguments, temporaries, inlined-block variables), for the debugger.
    var variables: [VarSlot] = []
    /// Source range of the code (blocks: the block literal).
    var start = 0, end = Int.max
    init(name: String, source: SourceFile) { self.name = name; self.source = source }
}

/// A named frame slot. Variables of inlined blocks are only meaningful inside `start..<end`.
struct VarSlot {
    let name: String
    let index: Int
    let isArg: Bool
    let start: Int
    let end: Int
}

/// A named variable cell (workspace variable or Smalltalk global).
public final class Binding {
    public let name: String
    public var value: AnyObject?
    /// False until first assignment for auto-declared workspace variables.
    public var defined: Bool
    init(name: String, value: AnyObject? = nil, defined: Bool) { self.name = name; self.value = value; self.defined = defined }
}

/// Heap-allocated activation record (method, doIt or block).
public final class STContext {
    let code: CodeInfo
    var temps: [AnyObject?]
    /// Lexically enclosing context (blocks only).
    let outer: STContext?
    let receiver: AnyObject?
    private let homeStorage: STContext?
    /// Dynamic caller, for backtraces. Cleared when the activation ends.
    var sender: STContext?
    /// Source offset of the node being evaluated.
    var pos: Int = 0
    /// False once a method/doIt activation has returned (non-local return target check).
    var alive = true
    /// The Smalltalk method of a method activation (super sends, slots).
    var method: STMethod?
    /// Slot storage of the receiver, fetched on first slot access.
    var slotStore: STSlots?

    init(code: CodeInfo, frameSize: Int, outer: STContext?, receiver: AnyObject?, home: STContext?, sender: STContext?) {
        self.code = code
        self.temps = frameSize == 0 ? [] : [AnyObject?](repeating: nil, count: frameSize)
        self.outer = outer
        self.receiver = receiver
        self.homeStorage = home
        self.sender = sender
    }

    var home: STContext { homeStorage ?? self }
    var isBlockContext: Bool { homeStorage != nil }

    var positionDescription: String {
        let (l, c) = code.source.lineColumn(pos)
        return "\(code.name) (\(code.source.name):\(l):\(c))"
    }
}

