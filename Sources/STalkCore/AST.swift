import Foundation
import STShim

typealias Prim = (STInterpreter, AnyObject?, [AnyObject?]) throws -> AnyObject?

/// AST node. `start`/`end` are source offsets. Nodes evaluate themselves.
class Node {
    let start: Int
    var end: Int
    /// Set on statement nodes whose text is wider than the node (a leading or trailing parenthesis).
    var statementExtent: (start: Int, end: Int)?
    init(start: Int, end: Int) { self.start = start; self.end = end }
    /// The source range of the node as a statement (for the debugger's step highlight).
    var statementRange: Range<Int> {
        let e = statementExtent ?? (start, end)
        return e.start..<max(e.start, e.end)
    }
    func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? { fatalError("abstract") }
}

final class LiteralNode: Node {
    let value: AnyObject?
    init(_ v: AnyObject?, start: Int, end: Int) { value = v; super.init(start: start, end: end) }
    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? { value }
}

enum VarRef {
    case unresolved
    case temp(depth: Int, index: Int)
    case workspace(Binding)
    case global(String)
    /// Instance variable of a Smalltalk-defined class (index into the receiver's slot storage).
    case slot(index: Int, name: String)
    case selfRef, superRef, thisContext, nilRef, trueRef, falseRef
}

final class VariableNode: Node {
    let name: String
    var ref: VarRef = .unresolved
    var classCache: AnyObject?
    init(_ name: String, start: Int, end: Int) { self.name = name; super.init(start: start, end: end) }

    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        switch ref {
        case .temp(let depth, let index):
            if depth == 0 { return ctx.temps[index] }
            var c = ctx
            for _ in 0..<depth { c = c.outer! }
            return c.temps[index]
        case .workspace(let b):
            if !b.defined {
                ctx.pos = start
                // Lowercase globals set by a host (`STalk.shared.setGlobal("model", ...)`) and C functions.
                if let g = I.globals[name] { return g.value }
                if let v = try I.bridge.apiConstant(name) { return v }
                if let f = try I.bridge.knownCFunction(name) { return f }
                throw I.makeError(STRuntimeError.self, "undefined variable '\(name)'")
            }
            return b.value
        case .global(let n):
            if let b = I.globals[n] { return b.value }
            if let c = classCache { return c }
            if let cls: AnyClass = NSClassFromString(n) { classCache = cls; return cls }
            ctx.pos = start
            // SDK constants and enum cases (API metadata), then C functions.
            if let v = try I.bridge.apiConstant(n) { if let o = v { classCache = o }; return v }
            if let f = try I.bridge.knownCFunction(n) { return f }
            throw I.makeError(STRuntimeError.self, "undefined global '\(n)' (not a class and not set in Smalltalk)")
        case .slot(let index, _):
            let h = ctx.home
            let s = try h.slotStore ?? I.loadSlots(h)
            return index < s.values.count ? s.values[index] : nil
        case .selfRef, .superRef: return ctx.receiver
        case .thisContext: return STContextRef(ctx)
        case .nilRef: return nil
        case .trueRef: return stTrue
        case .falseRef: return stFalse
        case .unresolved: throw I.makeError(STRuntimeError.self, "unresolved variable '\(name)'")
        }
    }
}

final class AssignNode: Node {
    let target: VariableNode
    let value: Node
    init(_ t: VariableNode, _ v: Node, start: Int, end: Int) { target = t; value = v; super.init(start: start, end: end) }

    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        let v = try value.eval(I, ctx)
        switch target.ref {
        case .temp(let depth, let index):
            var c = ctx
            for _ in 0..<depth { c = c.outer! }
            c.temps[index] = v
        case .workspace(let b):
            b.value = v
            b.defined = true
        case .global(let n):
            I.setGlobal(n, v)
        case .slot(let index, let name):
            let h = ctx.home
            let s = try h.slotStore ?? I.loadSlots(h)
            try I.assignSlot(s, index, name, v, h.receiver)
        default:
            throw I.makeError(STRuntimeError.self, "cannot assign to '\(target.name)'")
        }
        return v
    }
}

/// Per-call-site caches for primitive and ObjC dispatch.
final class SendSite {
    let selector: String
    let arity: Int
    private var _sel: Selector?
    var cachedKind: Kind?
    var prim: Prim?
    var planClass: AnyClass?
    var plan: CallPlan?
    /// Smalltalk-method cache: receiver class and registry epoch it is valid for.
    var mClass: AnyClass?
    var mEpoch = 0
    var mMethod: STMethod?
    var genericPrim: Prim?
    init(_ selector: String) { self.selector = selector; arity = selectorArity(selector) }
    var objcSelector: Selector {
        if let s = _sel { return s }
        let s = NSSelectorFromString(selector)
        _sel = s
        return s
    }
}

enum InlineKind {
    case none, ifTrue, ifFalse, ifTrueIfFalse, ifFalseIfTrue, and, or
    case whileTrue, whileFalse, whileTrueUnary, whileFalseUnary, repeatLoop
    case toDo, toByDo, timesRepeat, ifNil, ifNotNil, ifNilIfNotNil, ifNotNilIfNil
}

/// Periodically drains an autorelease pool inside long loops.
struct LoopPool {
    private var pool: UnsafeMutableRawPointer
    private var n = 0
    init() { pool = st_autorelease_pool_push() }
    @inline(__always) mutating func tick() {
        n &+= 1
        if n & 1023 == 0 { st_autorelease_pool_pop(pool); pool = st_autorelease_pool_push() }
    }
    /// tick() plus an interrupt check (loop back-edge).
    @inline(__always) mutating func tick(_ I: STInterpreter) throws {
        tick()
        try I.pollInterrupt()
    }
    func end() { st_autorelease_pool_pop(pool) }
}

final class MessageNode: Node {
    let receiver: Node
    let site: SendSite
    let args: [Node]
    /// Offset of the (first) selector part.
    let selStart: Int
    var inline: InlineKind = .none
    var isSuper: Bool { if let v = receiver as? VariableNode, case .superRef = v.ref { return true }; return false }

    init(receiver: Node, selector: String, args: [Node], selStart: Int, start: Int, end: Int) {
        self.receiver = receiver; self.site = SendSite(selector); self.args = args; self.selStart = selStart
        super.init(start: start, end: end)
    }

    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        if inline != .none { return try evalInline(I, ctx) }
        let r = try receiver.eval(I, ctx)
        var a: [AnyObject?] = []
        if !args.isEmpty {
            a.reserveCapacity(args.count)
            for n in args { a.append(try n.eval(I, ctx)) }
        }
        ctx.pos = selStart
        if isSuper { return try I.sendSuper(r, a, site, ctx) }
        return try I.send(r, a, site)
    }

    @inline(__always) private func body(_ i: Int, _ I: STInterpreter, _ ctx: STContext, _ arg: AnyObject? = nil) throws -> AnyObject? {
        try (args[i] as! BlockNode).evalInlined(I, ctx, arg)
    }

    private func checkBool(_ v: AnyObject?, _ I: STInterpreter, _ ctx: STContext) throws -> Bool {
        if v === stTrue { return true }
        if v === stFalse { return false }
        ctx.pos = selStart
        throw I.makeError(STRuntimeError.self, "#\(site.selector) expects a Boolean receiver/condition but got \(I.printString(v))")
    }

    private func evalInline(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        switch inline {
        case .ifTrue:
            return try checkBool(try receiver.eval(I, ctx), I, ctx) ? try body(0, I, ctx) : nil
        case .ifFalse:
            return try checkBool(try receiver.eval(I, ctx), I, ctx) ? nil : try body(0, I, ctx)
        case .ifTrueIfFalse:
            return try body(try checkBool(try receiver.eval(I, ctx), I, ctx) ? 0 : 1, I, ctx)
        case .ifFalseIfTrue:
            return try body(try checkBool(try receiver.eval(I, ctx), I, ctx) ? 1 : 0, I, ctx)
        case .and:
            return try checkBool(try receiver.eval(I, ctx), I, ctx) ? try body(0, I, ctx) : stFalse
        case .or:
            return try checkBool(try receiver.eval(I, ctx), I, ctx) ? stTrue : try body(0, I, ctx)
        case .whileTrue, .whileFalse, .whileTrueUnary, .whileFalseUnary:
            let cond = receiver as! BlockNode
            let want = (inline == .whileTrue || inline == .whileTrueUnary)
            let hasBody = (inline == .whileTrue || inline == .whileFalse)
            var lp = LoopPool()
            defer { lp.end() }
            while try checkBool(try cond.evalInlined(I, ctx, nil), I, ctx) == want {
                if hasBody { _ = try body(0, I, ctx) }
                try lp.tick(I)
            }
            return nil
        case .repeatLoop:
            let b = receiver as! BlockNode
            var lp = LoopPool()
            defer { lp.end() }
            while true { _ = try b.evalInlined(I, ctx, nil); try lp.tick(I) }
        case .toDo, .toByDo:
            let from = try receiver.eval(I, ctx)
            let to = try args[0].eval(I, ctx)
            let by: AnyObject? = inline == .toByDo ? try args[1].eval(I, ctx) : makeInt(1)
            let blk = args[args.count - 1] as! BlockNode
            let slot = blk.paramSlots[0]
            ctx.pos = selStart
            guard let f = numValue(from), let t = numValue(to), let s = numValue(by) else {
                throw I.makeError(STTypeMismatch.self, "#\(site.selector) expects numbers")
            }
            var lp = LoopPool()
            defer { lp.end() }
            if case .int(let fi) = f, case .int(let ti) = t, case .int(let si) = s {
                if si == 0 { throw I.makeError(STRuntimeError.self, "step must not be zero") }
                var i = fi
                while si > 0 ? i <= ti : i >= ti {
                    _ = try blk.evalInlined(I, ctx, makeInt(i), slot: slot)
                    try lp.tick(I)
                    let (n, o) = i.addingReportingOverflow(si)
                    if o { break }
                    i = n
                }
            } else {
                let fd = f.double, td = t.double, sd = s.double
                if sd == 0 { throw I.makeError(STRuntimeError.self, "step must not be zero") }
                var x = fd
                while sd > 0 ? x <= td : x >= td {
                    _ = try blk.evalInlined(I, ctx, makeDouble(x), slot: slot)
                    try lp.tick(I)
                    x += sd
                }
            }
            return from
        case .timesRepeat:
            let r = try receiver.eval(I, ctx)
            guard let n = intValue(r) else {
                ctx.pos = selStart
                throw I.makeError(STTypeMismatch.self, "timesRepeat: expects an integer receiver")
            }
            var lp = LoopPool()
            defer { lp.end() }
            var k: Int64 = 0
            while k < n { _ = try body(0, I, ctx); try lp.tick(I); k += 1 }
            return r
        case .ifNil:
            let r = try receiver.eval(I, ctx)
            return r == nil ? try body(0, I, ctx) : r
        case .ifNotNil:
            let r = try receiver.eval(I, ctx)
            return r != nil ? try body(0, I, ctx, r) : nil
        case .ifNilIfNotNil:
            let r = try receiver.eval(I, ctx)
            return r == nil ? try body(0, I, ctx) : try body(1, I, ctx, r)
        case .ifNotNilIfNil:
            let r = try receiver.eval(I, ctx)
            return r != nil ? try body(0, I, ctx, r) : try body(1, I, ctx)
        case .none:
            fatalError("not inlined")
        }
    }
}

final class CascadePart {
    let site: SendSite
    let args: [Node]
    let selStart: Int
    init(site: SendSite, args: [Node], selStart: Int) { self.site = site; self.args = args; self.selStart = selStart }
}

final class CascadeNode: Node {
    let receiver: Node
    let parts: [CascadePart]
    init(receiver: Node, parts: [CascadePart], start: Int, end: Int) {
        self.receiver = receiver; self.parts = parts; super.init(start: start, end: end)
    }
    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        let r = try receiver.eval(I, ctx)
        var isSuper = false
        if let v = receiver as? VariableNode, case .superRef = v.ref { isSuper = true }
        var last: AnyObject? = nil
        for p in parts {
            var a: [AnyObject?] = []
            for n in p.args { a.append(try n.eval(I, ctx)) }
            ctx.pos = p.selStart
            last = isSuper ? try I.sendSuper(r, a, p.site, ctx) : try I.send(r, a, p.site)
        }
        return last
    }
}

final class BlockNode: Node {
    let params: [String]
    let temps: [String]
    var body: [Node]
    var frameSize = 0
    var info: CodeInfo!
    var inlined = false
    var paramSlots: [Int] = []
    var tempSlots: [Int] = []
    let source: SourceFile

    init(params: [String], temps: [String], body: [Node], source: SourceFile, start: Int, end: Int) {
        self.params = params; self.temps = temps; self.body = body; self.source = source
        super.init(start: start, end: end)
    }

    var sourceText: String { source.text(start, end) }

    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        STBlock(node: self, outer: ctx, receiver: ctx.receiver, home: ctx.home, interpreter: I)
    }

    /// Evaluates an inlined block in the enclosing frame.
    @inline(__always) func evalInlined(_ I: STInterpreter, _ ctx: STContext, _ arg: AnyObject?, slot: Int? = nil) throws -> AnyObject? {
        for t in tempSlots { ctx.temps[t] = nil }
        if let s = slot ?? paramSlots.first { ctx.temps[s] = arg }
        var last: AnyObject? = nil
        for n in body {
            if I.debugStepping { try I.debugStatement(n, ctx) }
            last = try n.eval(I, ctx)
        }
        return last
    }
}

final class ReturnNode: Node {
    let value: Node
    init(_ v: Node, start: Int, end: Int) { value = v; super.init(start: start, end: end) }
    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        let v = try value.eval(I, ctx)
        let home = ctx.home
        if !home.alive {
            ctx.pos = start
            throw I.makeError(STBlockCannotReturn.self, "block cannot return: its home context has already returned")
        }
        throw Unwind.nonLocalReturn(v, home)
    }
}

final class ArrayNode: Node {
    let elements: [Node]
    init(_ e: [Node], start: Int, end: Int) { elements = e; super.init(start: start, end: end) }
    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        let a = NSMutableArray(capacity: elements.count)
        for e in elements { a.add(toCollection(try e.eval(I, ctx))) }
        return a
    }
}

final class DictNode: Node {
    let pairs: [(Node, Node)]
    init(_ p: [(Node, Node)], start: Int, end: Int) { pairs = p; super.init(start: start, end: end) }
    override func eval(_ I: STInterpreter, _ ctx: STContext) throws -> AnyObject? {
        let d = NSMutableDictionary(capacity: pairs.count)
        for (k, v) in pairs {
            guard let key = try k.eval(I, ctx) else {
                ctx.pos = k.start
                throw I.makeError(STRuntimeError.self, "dictionary key must not be nil")
            }
            d.setObject(toCollection(try v.eval(I, ctx)), forKey: try I.dictKey(key))
        }
        return d
    }
}
