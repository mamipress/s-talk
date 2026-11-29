import Foundation
import STShim

/// Primitive tables (DESIGN 3.2 step 1), indexed by receiver kind. Non-nil kinds fall back to the object table.
enum Primitives {
    static let tables: [[String: Prim]] = {
        var t = [[String: Prim]](repeating: [:], count: Kind.object.rawValue + 1)
        registerObject(&t[Kind.object.rawValue])
        registerNil(&t[Kind.nilKind.rawValue])
        registerBoolean(&t[Kind.boolean.rawValue])
        registerNumber(&t[Kind.number.rawValue])
        registerString(&t[Kind.string.rawValue])
        registerSymbol(&t[Kind.symbol.rawValue])
        registerBlock(&t[Kind.block.rawValue])
        registerObjCBlock(&t[Kind.objcBlock.rawValue])
        registerArray(&t[Kind.array.rawValue])
        registerDictionary(&t[Kind.dictionary.rawValue])
        registerSet(&t[Kind.set.rawValue])
        registerClass(&t[Kind.klass.rawValue])
        registerStruct(&t[Kind.structValue.rawValue])
        registerError(&t[Kind.error.rawValue])
        registerRef(&t[Kind.ref.rawValue])
        registerPointer(&t[Kind.pointer.rawValue])
        registerAssociation(&t[Kind.association.rawValue])
        registerCFunction(&t[Kind.cfunction.rawValue])
        registerSys(&t[Kind.sys.rawValue])
        registerTranscript(&t[Kind.transcript.rawValue])
        registerSmalltalk(&t[Kind.smalltalk.rawValue])
        registerContext(&t[Kind.context.rawValue])
        registerExceptionSet(&t[Kind.exceptionSet.rawValue])
        return t
    }()

    static func lookup(_ k: Kind, _ sel: String) -> Prim? {
        if let p = tables[k.rawValue][sel] { return p }
        if k == .nilKind || k == .object { return nil }
        return tables[Kind.object.rawValue][sel]
    }

    /// Primitive specific to the receiver kind (not the generic object table).
    static func specific(_ k: Kind, _ sel: String) -> Prim? {
        k == .object ? nil : tables[k.rawValue][sel]
    }
    /// Generic object primitive (behind Smalltalk-defined methods in the lookup order).
    static func generic(_ k: Kind, _ sel: String) -> Prim? {
        k == .nilKind ? nil : tables[Kind.object.rawValue][sel]
    }

    static func selectors(for k: Kind) -> [String] {
        var s = Array(tables[k.rawValue].keys)
        if k != .nilKind && k != .object { s += tables[Kind.object.rawValue].keys }
        return s
    }
}

// MARK: argument helpers

extension STInterpreter {
    func typeError(_ sel: String, _ expected: String, _ v: AnyObject?) -> STError {
        makeError(STTypeMismatch.self, "#\(sel) expects \(expected) but got \(printString(v))")
    }

    func argInt(_ v: AnyObject?, _ sel: String) throws -> Int64 {
        guard !isBoolean(v), let i = intValue(v) else { throw typeError(sel, "an integer", v) }
        return i
    }

    func argNum(_ v: AnyObject?, _ sel: String) throws -> Num {
        guard let n = numValue(v) else { throw typeError(sel, "a number", v) }
        return n
    }

    func argString(_ v: AnyObject?, _ sel: String) throws -> String {
        if let s = v as? String { return s }
        if let s = v as? STSymbol { return s.name }
        throw typeError(sel, "a String", v)
    }

    func argBool(_ v: AnyObject?, _ sel: String) throws -> Bool {
        if v === stTrue { return true }
        if v === stFalse { return false }
        throw typeError(sel, "a Boolean", v)
    }

    func argBlock(_ v: AnyObject?, _ sel: String) throws -> STBlock {
        guard let b = v as? STBlock else { throw typeError(sel, "a block", v) }
        return b
    }

    /// Evaluates a "valuable": a block (with args), a symbol (performed on the first arg), or any other value (itself, if no args).
    func value(of v: AnyObject?, _ args: [AnyObject?], _ sel: String) throws -> AnyObject? {
        if let b = v as? STBlock { return try callBlock(b, args) }
        if let s = v as? STSymbol, !args.isEmpty {
            return try send(args[0], s.name, Array(args.dropFirst()))
        }
        if kindOf(v) == .objcBlock { return try bridge.callObjCBlock(v!, args) }
        if args.isEmpty { return v }
        throw typeError(sel, "a block", v)
    }

    func truth(_ v: AnyObject?, _ sel: String) throws -> Bool {
        if v === stTrue { return true }
        if v === stFalse { return false }
        throw makeError(STTypeMismatch.self, "the block given to #\(sel) must answer a Boolean, not \(printString(v))")
    }

    func isEqual(_ a: AnyObject?, _ b: AnyObject?) throws -> Bool {
        try send(a, "=", [b]) === stTrue
    }

    func output(_ s: String) { transcriptOutput(s) }
}

// MARK: object / nil / boolean

extension Primitives {
    static func registerObject(_ t: inout [String: Prim]) {
        t["=="] = { _, r, a in stBool(r === a[0]) }
        t["~~"] = { _, r, a in stBool(r !== a[0]) }
        t["="] = { I, r, a in
            if r === a[0] { return stTrue }
            guard let o = r, let other = a[0] else { return stFalse }
            if object_isClass(o) { return stFalse }
            return try I.send(o, "isEqual:", [other])
        }
        t["~="] = { I, r, a in stBool(try !I.isEqual(r, a[0])) }
        t["isNil"] = { _, _, _ in stFalse }
        t["notNil"] = { _, _, _ in stTrue }
        t["isEmptyOrNil"] = { _, _, _ in stFalse }
        t["ifNil:"] = { _, r, _ in r }
        t["ifNotNil:"] = { I, r, a in try I.value(of: a[0], (a[0] as? STBlock)?.numArgs == 0 ? [] : [r], "ifNotNil:") }
        t["ifNil:ifNotNil:"] = { I, r, a in try I.value(of: a[1], (a[1] as? STBlock)?.numArgs == 0 ? [] : [r], "ifNil:ifNotNil:") }
        t["ifNotNil:ifNil:"] = { I, r, a in try I.value(of: a[0], (a[0] as? STBlock)?.numArgs == 0 ? [] : [r], "ifNotNil:ifNil:") }
        t["printString"] = { I, r, _ in I.printString(r) as NSString }
        t["displayString"] = { I, r, _ in I.displayString(r) as NSString }
        t["printNl"] = { I, r, _ in I.output(I.printString(r) + "\n"); return r }
        t["displayNl"] = { I, r, _ in I.output(I.displayString(r) + "\n"); return r }
        t["yourself"] = { _, r, _ in r }
        t["->"] = { _, r, a in STAssociation(r, a[0]) }
        t["isKindOf:"] = { I, r, a in
            guard let c = a[0], object_isClass(c) else { throw I.typeError("isKindOf:", "a class", a[0]) }
            var k: AnyClass? = object_getClass(r)
            while let x = k { if x === c { return stTrue }; k = class_getSuperclass(x) }
            return stFalse
        }
        t["isMemberOf:"] = { I, r, a in
            guard let c = a[0], object_isClass(c) else { throw I.typeError("isMemberOf:", "a class", a[0]) }
            return stBool(object_getClass(r) === c)
        }
        t["respondsTo:"] = { I, r, a in
            let sel = try I.argString(a[0], "respondsTo:")
            if Primitives.lookup(kindOf(r), sel) != nil { return stTrue }
            guard let o = r else { return stFalse }
            return stBool(I.withoutDebugger { st_responds(Unmanaged.passUnretained(o).toOpaque(), NSSelectorFromString(sel)) })
        }
        t["perform:"] = { I, r, a in try I.send(r, try I.argString(a[0], "perform:"), []) }
        t["perform:with:"] = { I, r, a in try I.send(r, try I.argString(a[0], "perform:with:"), [a[1]]) }
        t["perform:with:with:"] = { I, r, a in try I.send(r, try I.argString(a[0], "perform:with:with:"), [a[1], a[2]]) }
        t["perform:with:with:with:"] = { I, r, a in try I.send(r, try I.argString(a[0], "perform:with:with:with:"), [a[1], a[2], a[3]]) }
        t["perform:withArguments:"] = { I, r, a in
            guard let arr = a[1] as? NSArray else { throw I.typeError("perform:withArguments:", "an Array", a[1]) }
            return try I.send(r, try I.argString(a[0], "perform:withArguments:"), (0..<arrayCount(arr)).map { arrayAt(arr, $0) })
        }
        t["error:"] = { I, _, a in throw I.makeError(STRuntimeError.self, try I.argString(a[0], "error:")) }
        t["halt"] = { I, r, _ in try I.debugHalt(nil); return r }
        t["halt:"] = { I, r, a in try I.debugHalt(try I.argString(a[0], "halt:")); return r }
        t["isString"] = { _, r, _ in stBool(r is NSString) }
        t["isSymbol"] = { _, r, _ in stBool(r is STSymbol) }
        t["isNumber"] = { _, r, _ in stBool(numValue(r) != nil) }
        t["isBlock"] = { _, r, _ in stBool(r is STBlock) }
        t["isArray"] = { _, r, _ in stBool(r is NSArray) }
        t["isClass"] = { _, r, _ in stBool(r.map { object_isClass($0) } ?? false) }
        t["isBoolean"] = { _, r, _ in stBool(isBoolean(r)) }
        t["isDictionary"] = { _, r, _ in stBool(r is NSDictionary) }
        t["inspect"] = { I, r, _ in
            guard let tools = I.tools else { throw I.makeError(STRuntimeError.self, "inspect needs the s-talk GUI tools (STalkKit)") }
            tools.inspect(r)
            return r
        }
    }

    static func registerNil(_ t: inout [String: Prim]) {
        t["isNil"] = { _, _, _ in stTrue }
        t["notNil"] = { _, _, _ in stFalse }
        t["isEmptyOrNil"] = { _, _, _ in stTrue }
        t["ifNil:"] = { I, _, a in try I.value(of: a[0], [], "ifNil:") }
        t["ifNotNil:"] = { _, _, _ in nil }
        t["ifNil:ifNotNil:"] = { I, _, a in try I.value(of: a[0], [], "ifNil:ifNotNil:") }
        t["ifNotNil:ifNil:"] = { I, _, a in try I.value(of: a[1], [], "ifNotNil:ifNil:") }
        t["printString"] = { _, _, _ in "nil" as NSString }
        t["displayString"] = { _, _, _ in "nil" as NSString }
        t["printNl"] = { I, _, _ in I.output("nil\n"); return nil }
        t["displayNl"] = { I, _, _ in I.output("nil\n"); return nil }
        t["=="] = { _, _, a in stBool(a[0] == nil) }
        t["~~"] = { _, _, a in stBool(a[0] != nil) }
        t["="] = { _, _, a in stBool(a[0] == nil) }
        t["~="] = { _, _, a in stBool(a[0] != nil) }
        t["isString"] = { _, _, _ in stFalse }
        t["isNumber"] = { _, _, _ in stFalse }
        t["isSymbol"] = { _, _, _ in stFalse }
        t["isBlock"] = { _, _, _ in stFalse }
        t["yourself"] = { _, _, _ in nil }
        t["class"] = { _, _, _ in STUndefinedObject.self }
        t["isKindOf:"] = { _, _, _ in stFalse }
        t["inspect"] = { I, _, _ in
            guard let tools = I.tools else { throw I.makeError(STRuntimeError.self, "inspect needs the s-talk GUI tools (STalkKit)") }
            tools.inspect(nil)
            return nil
        }
        t["halt"] = { I, _, _ in try I.debugHalt(nil); return nil }
        t["halt:"] = { I, _, a in try I.debugHalt(try I.argString(a[0], "halt:")); return nil }
        t["respondsTo:"] = { _, _, a in
            guard let s = (a[0] as? STSymbol)?.name ?? (a[0] as? String) else { return stFalse }
            return stBool(Primitives.tables[Kind.nilKind.rawValue][s] != nil)
        }
    }

    static func registerBoolean(_ t: inout [String: Prim]) {
        t["not"] = { _, r, _ in stBool(r !== stTrue) }
        t["&"] = { I, r, a in let b = try I.argBool(a[0], "&"); return stBool(r === stTrue && b) }
        t["|"] = { I, r, a in let b = try I.argBool(a[0], "|"); return stBool(r === stTrue || b) }
        t["and:"] = { I, r, a in r === stTrue ? try I.value(of: a[0], [], "and:") : stFalse }
        t["or:"] = { I, r, a in r === stTrue ? stTrue : try I.value(of: a[0], [], "or:") }
        t["xor:"] = { I, r, a in stBool((r === stTrue) != (try I.argBool(a[0], "xor:"))) }
        t["eqv:"] = { I, r, a in stBool((r === stTrue) == (try I.argBool(a[0], "eqv:"))) }
        t["ifTrue:"] = { I, r, a in r === stTrue ? try I.value(of: a[0], [], "ifTrue:") : nil }
        t["ifFalse:"] = { I, r, a in r === stTrue ? nil : try I.value(of: a[0], [], "ifFalse:") }
        t["ifTrue:ifFalse:"] = { I, r, a in try I.value(of: a[r === stTrue ? 0 : 1], [], "ifTrue:ifFalse:") }
        t["ifFalse:ifTrue:"] = { I, r, a in try I.value(of: a[r === stTrue ? 1 : 0], [], "ifFalse:ifTrue:") }
        t["="] = { _, r, a in stBool(r === a[0]) }
        t["asString"] = { _, r, _ in (r === stTrue ? "true" : "false") as NSString }
    }
}
