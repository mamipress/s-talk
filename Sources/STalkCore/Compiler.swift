import Foundation

/// A compiled top-level statement (or doIt): resolved nodes plus its frame size.
public final class DoItCode {
    let statements: [Node]
    let frameSize: Int
    let info: CodeInfo
    public let start: Int
    public let end: Int
    init(statements: [Node], frameSize: Int, info: CodeInfo) {
        self.statements = statements; self.frameSize = frameSize; self.info = info
        start = statements.first?.start ?? 0
        end = statements.last?.end ?? 0
    }
}

/// A compiled source unit: one DoItCode per top-level statement, plus comments (for golden tests).
public final class CompiledUnit {
    public let source: SourceFile
    public let statements: [DoItCode]
    public let comments: [(start: Int, end: Int, text: String)]
    init(source: SourceFile, statements: [DoItCode], comments: [Comment]) {
        self.source = source; self.statements = statements
        self.comments = comments.map { ($0.start, $0.end, $0.text) }
    }
}

/// Variables visible inside a method or class-variable initializer of a class definition.
struct MethodScope {
    init(slots: [String], classSide: Bool, className: String, classVariable: @escaping (String) -> Binding?, hiddenSlots: [String] = []) {
        self.slots = slots; self.classSide = classSide; self.className = className; self.classVariable = classVariable
        self.hiddenSlots = hiddenSlots
    }
    /// Instance variables of the receiver's class (inherited first); empty on the class side.
    let slots: [String]
    /// Instance variables not visible here (class side), for a clearer error.
    var hiddenSlots: [String] = []
    let classSide: Bool
    let className: String
    let classVariable: (String) -> Binding?
}

/// Resolves variables to frame slots / bindings and marks inlinable control messages.
final class Compiler {
    private final class Frame {
        var size = 0
        var vars: [VarSlot] = []
        let parent: Frame?
        init(parent: Frame?) { self.parent = parent }
    }
    private struct Entry { let name: String; let frame: Frame; let index: Int; let isArg: Bool }

    private let interp: STInterpreter
    private let source: SourceFile
    private var entries: [Entry] = []
    private var frame = Frame(parent: nil)
    private var codeName = "doIt"
    private var scope: MethodScope?
    private(set) var usesSlots = false
    /// Range of the inlined block being resolved (its variables are only visible there).
    private var inlineRange: (Int, Int)?
    /// Debugger evaluation in a frame: free lowercase names are workspace variables, `^` is rejected.
    private var evalMode = false

    private func info(_ name: String) -> CodeInfo {
        let i = CodeInfo(name: name, source: source)
        i.variables = frame.vars
        return i
    }

    init(_ interp: STInterpreter, _ source: SourceFile) { self.interp = interp; self.source = source }

    /// Compiles a method body. Returns the frame size (arguments first, then temporaries).
    func compileMethod(_ m: MethodDef, scope: MethodScope, name: String) throws -> (frameSize: Int, info: CodeInfo) {
        entries = []; frame = Frame(parent: nil); codeName = name; self.scope = scope; usesSlots = false
        defer { self.scope = nil }
        var seen = Set<String>()
        for p in m.params { declare(p, isArg: true); seen.insert(p) }
        for t in m.temps {
            if seen.contains(t) { throw err("temporary '\(t)' shadows an argument of #\(m.selector)", at: m.start) }
            declare(t, isArg: false)
        }
        for s in m.body { try resolve(s) }
        return (frame.size, info(name))
    }

    /// Compiles a class-variable initializer (self is the class).
    func compileInitializer(_ n: Node, scope: MethodScope, name: String) throws -> DoItCode {
        entries = []; frame = Frame(parent: nil); codeName = name; self.scope = scope
        defer { self.scope = nil }
        try resolve(n)
        return DoItCode(statements: [n], frameSize: frame.size, info: info(name))
    }

    private func err(_ msg: String, at offset: Int) -> STSyntaxError {
        let (l, c) = source.lineColumn(offset)
        return syntaxError(msg, line: l, column: c, file: source.path)
    }

    func compileDoIt(_ stmts: [Node], name: String = "doIt") throws -> DoItCode {
        entries = []; frame = Frame(parent: nil); codeName = name
        for s in stmts { try resolve(s) }
        return DoItCode(statements: stmts, frameSize: frame.size, info: info(name))
    }

    /// Debugger: compiles statements as if they were a block written inside a paused frame. `chain[0]` holds the
    /// variables of that frame, `chain[1]` those of its lexically enclosing frame, and so on.
    func compileInFrame(_ stmts: [Node], temps: [String], chain: [[VarSlot]], scope: MethodScope?) throws -> DoItCode {
        entries = []; codeName = "doIt"; self.scope = scope; evalMode = true; inlineRange = nil
        defer { self.scope = nil; evalMode = false }
        var parent: Frame? = nil
        for level in chain.reversed() {
            let f = Frame(parent: parent)
            for v in level { entries.append(Entry(name: v.name, frame: f, index: v.index, isArg: false)) }
            parent = f
        }
        frame = Frame(parent: parent)
        for t in temps { declare(t, isArg: false) }
        for s in stmts { try resolve(s) }
        return DoItCode(statements: stmts, frameSize: frame.size, info: info("doIt"))
    }

    private func err(_ msg: String, _ n: Node) -> STSyntaxError { err(msg, at: n.start) }

    @discardableResult private func declare(_ name: String, isArg: Bool) -> Int {
        let idx = frame.size
        frame.size += 1
        entries.append(Entry(name: name, frame: frame, index: idx, isArg: isArg))
        let r = inlineRange ?? (0, Int.max)
        frame.vars.append(VarSlot(name: name, index: idx, isArg: isArg, start: r.0, end: r.1))
        return idx
    }

    private func resolve(_ n: Node) throws {
        switch n {
        case let v as VariableNode:
            try resolveVar(v, assigning: false)
        case let a as AssignNode:
            try resolve(a.value)
            try resolveVar(a.target, assigning: true)
        case let m as MessageNode:
            m.inline = inlineKind(m)
            switch m.inline {
            case .whileTrue, .whileFalse, .whileTrueUnary, .whileFalseUnary, .repeatLoop:
                try resolveInlined(m.receiver as! BlockNode)
            default:
                try resolve(m.receiver)
            }
            for (i, a) in m.args.enumerated() {
                if m.inline != .none, let b = a as? BlockNode, isInlinedArg(m.inline, i, m.args.count) {
                    try resolveInlined(b)
                } else {
                    try resolve(a)
                }
            }
        case let c as CascadeNode:
            try resolve(c.receiver)
            for p in c.parts { for a in p.args { try resolve(a) } }
        case let b as BlockNode:
            try resolveBlock(b)
        case let r as ReturnNode:
            if evalMode { throw err("^ cannot be used in an expression evaluated in a debugger frame", r) }
            try resolve(r.value)
        case let a as ArrayNode:
            for e in a.elements { try resolve(e) }
        case let d as DictNode:
            for (k, v) in d.pairs { try resolve(k); try resolve(v) }
        default:
            break
        }
    }

    private func isInlinedArg(_ k: InlineKind, _ i: Int, _ count: Int) -> Bool {
        switch k {
        case .toDo, .toByDo: return i == count - 1
        default: return true
        }
    }

    private func inlineKind(_ m: MessageNode) -> InlineKind {
        if m.isSuper { return .none }
        func blk(_ n: Node, _ params: Int) -> Bool { (n as? BlockNode).map { $0.params.count == params } ?? false }
        func blk01(_ n: Node) -> Bool { blk(n, 0) || blk(n, 1) }
        let a = m.args
        switch m.site.selector {
        case "ifTrue:": return blk(a[0], 0) ? .ifTrue : .none
        case "ifFalse:": return blk(a[0], 0) ? .ifFalse : .none
        case "ifTrue:ifFalse:": return blk(a[0], 0) && blk(a[1], 0) ? .ifTrueIfFalse : .none
        case "ifFalse:ifTrue:": return blk(a[0], 0) && blk(a[1], 0) ? .ifFalseIfTrue : .none
        case "and:": return blk(a[0], 0) ? .and : .none
        case "or:": return blk(a[0], 0) ? .or : .none
        case "whileTrue:": return blk(m.receiver, 0) && blk(a[0], 0) ? .whileTrue : .none
        case "whileFalse:": return blk(m.receiver, 0) && blk(a[0], 0) ? .whileFalse : .none
        case "whileTrue": return blk(m.receiver, 0) ? .whileTrueUnary : .none
        case "whileFalse": return blk(m.receiver, 0) ? .whileFalseUnary : .none
        case "repeat": return blk(m.receiver, 0) ? .repeatLoop : .none
        case "to:do:": return blk(a[1], 1) ? .toDo : .none
        case "to:by:do:": return blk(a[2], 1) ? .toByDo : .none
        case "timesRepeat:": return blk(a[0], 0) ? .timesRepeat : .none
        case "ifNil:": return blk(a[0], 0) ? .ifNil : .none
        case "ifNotNil:": return blk01(a[0]) ? .ifNotNil : .none
        case "ifNil:ifNotNil:": return blk(a[0], 0) && blk01(a[1]) ? .ifNilIfNotNil : .none
        case "ifNotNil:ifNil:": return blk01(a[0]) && blk(a[1], 0) ? .ifNotNilIfNil : .none
        default: return .none
        }
    }

    private func resolveBlock(_ b: BlockNode) throws {
        let mark = entries.count, savedFrame = frame, savedName = codeName, savedRange = inlineRange
        frame = Frame(parent: savedFrame)
        inlineRange = nil
        for p in b.params { declare(p, isArg: true) }
        for t in b.temps { declare(t, isArg: false) }
        codeName = "[] in " + savedName
        b.info = CodeInfo(name: codeName, source: source)
        for s in b.body { try resolve(s) }
        b.frameSize = frame.size
        b.info.variables = frame.vars
        b.info.start = b.start
        b.info.end = b.end
        entries.removeSubrange(mark...)
        frame = savedFrame
        codeName = savedName
        inlineRange = savedRange
    }

    private func resolveInlined(_ b: BlockNode) throws {
        let mark = entries.count, savedRange = inlineRange
        inlineRange = (b.start, b.end)
        defer { inlineRange = savedRange }
        b.inlined = true
        b.paramSlots = b.params.map { declare($0, isArg: true) }
        b.tempSlots = b.temps.map { declare($0, isArg: false) }
        for s in b.body { try resolve(s) }
        entries.removeSubrange(mark...)
    }

    private func resolveVar(_ v: VariableNode, assigning: Bool) throws {
        switch v.name {
        case "self": v.ref = .selfRef; return
        case "super": v.ref = .superRef; return
        case "thisContext": v.ref = .thisContext; return
        case "nil": v.ref = .nilRef; return
        case "true": v.ref = .trueRef; return
        case "false": v.ref = .falseRef; return
        default: break
        }
        for e in entries.reversed() where e.name == v.name {
            if assigning && e.isArg { throw err("cannot assign to argument '\(v.name)'", v) }
            var depth = 0
            var f: Frame? = frame
            while let ff = f, ff !== e.frame { depth += 1; f = ff.parent }
            v.ref = .temp(depth: depth, index: e.index)
            return
        }
        if let sc = scope {
            if let i = sc.slots.firstIndex(of: v.name) {
                v.ref = .slot(index: i, name: v.name)
                usesSlots = true
                return
            }
            if let b = sc.classVariable(v.name) { v.ref = .workspace(b); return }
            if sc.hiddenSlots.contains(v.name) {
                throw err("class-side methods cannot use instance variable '\(v.name)' of \(sc.className)", v)
            }
        }
        if let first = v.name.unicodeScalars.first, CharacterSet.uppercaseLetters.contains(first) {
            v.ref = .global(v.name)
            return
        }
        if let sc = scope, !evalMode {
            // Inside methods, lowercase free names are globals set by the host (e.g. `sys`) or C functions.
            if assigning {
                throw err("undeclared variable '\(v.name)' in \(sc.className) (declare it as a temporary, an instance variable or a class variable)", v)
            }
            v.ref = .global(v.name)
            return
        }
        v.ref = .workspace(interp.workspaceBinding(v.name))
    }
}
