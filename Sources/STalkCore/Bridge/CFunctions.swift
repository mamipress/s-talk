import Foundation
import STShim

/// A C function callable from Smalltalk with value / value: ... / valueWithArguments:.
@objc(STCFunction) public final class STCFunction: NSObject {
    public let name: String
    public let types: String
    let ret: STType
    let args: [STType]
    let fn: UnsafeMutableRawPointer
    let variadic: VariadicKind?
    /// Block signatures by argument index (from the API metadata).
    var blockSignatures: [Int: String] = [:]
    /// Variadic according to the API metadata but without a known argument convention: fixed arguments only.
    var fixedArgumentsOnly = false
    private var cif: UnsafeMutablePointer<ffi_cif>?

    init(name: String, types: String, fn: UnsafeMutableRawPointer) throws {
        self.name = name; self.types = types; self.fn = fn
        let sig = try TypeEncoding.parseSignature(types)
        ret = sig[0]
        args = Array(sig.dropFirst())
        variadic = Variadic.functions[name]
        super.init()
    }

    public override var description: String { "a CFunction(\(name) '\(types)')" }

    func preparedCif() throws -> UnsafeMutablePointer<ffi_cif> {
        if let c = cif { return c }
        let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: max(args.count, 1))
        for (i, t) in args.enumerated() { atypes[i] = try TypeEncoding.ffiType(t) }
        let c = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
        guard st_ffi_prep_cif(c, UInt32(args.count), try TypeEncoding.ffiType(ret), atypes) == 0 else {
            throw TypeError(message: "ffi_prep_cif failed")
        }
        cif = c
        return c
    }
}

enum CFunctionTable {
    static let R = "{CGRect={CGPoint=dd}{CGSize=dd}}", P = "{CGPoint=dd}", S = "{CGSize=dd}", G = "{_NSRange=QQ}"
    static let E = "{NSEdgeInsets=dddd}"
    /// Built-in type table: return type first, then argument types.
    static let types: [String: String] = [
        "NSMakeRect": R + "dddd", "NSMakePoint": P + "dd", "NSMakeSize": S + "dd", "NSMakeRange": G + "QQ",
        "CGRectMake": R + "dddd", "CGPointMake": P + "dd", "CGSizeMake": S + "dd", "NSEdgeInsetsMake": E + "dddd",
        "NSStringFromRect": "@" + R, "NSStringFromPoint": "@" + P, "NSStringFromSize": "@" + S, "NSStringFromRange": "@" + G,
        "NSRectFromString": R + "@", "NSPointFromString": P + "@", "NSSizeFromString": S + "@", "NSRangeFromString": G + "@",
        "NSEqualRects": "B" + R + R, "NSEqualPoints": "B" + P + P, "NSEqualSizes": "B" + S + S, "NSEqualRanges": "B" + G + G,
        "NSIsEmptyRect": "B" + R, "NSContainsRect": "B" + R + R, "NSIntersectsRect": "B" + R + R, "NSPointInRect": "B" + P + R,
        "NSIntersectionRect": R + R + R, "NSUnionRect": R + R + R, "NSInsetRect": R + R + "dd", "NSOffsetRect": R + R + "dd",
        "NSIntegralRect": R + R,
        "NSMinX": "d" + R, "NSMidX": "d" + R, "NSMaxX": "d" + R, "NSMinY": "d" + R, "NSMidY": "d" + R, "NSMaxY": "d" + R,
        "NSWidth": "d" + R, "NSHeight": "d" + R,
        "NSMaxRange": "Q" + G, "NSLocationInRange": "BQ" + G, "NSUnionRange": G + G + G, "NSIntersectionRange": G + G + G,
        "CGRectGetWidth": "d" + R, "CGRectGetHeight": "d" + R, "CGRectGetMinX": "d" + R, "CGRectGetMaxX": "d" + R,
        "CGRectGetMinY": "d" + R, "CGRectGetMaxY": "d" + R, "CGRectGetMidX": "d" + R, "CGRectGetMidY": "d" + R,
        "CGRectContainsPoint": "B" + R + P, "CGRectIntersectsRect": "B" + R + R, "CGRectEqualToRect": "B" + R + R,
        "CGRectInset": R + R + "dd", "CGRectOffset": R + R + "dd", "CGRectUnion": R + R + R, "CGRectIntersection": R + R + R,
        "NSStringFromClass": "@#", "NSClassFromString": "#@", "NSStringFromSelector": "@:", "NSSelectorFromString": ":@",
        "NSHomeDirectory": "@", "NSTemporaryDirectory": "@", "NSUserName": "@", "NSFullUserName": "@",
        "NSOpenStepRootDirectory": "@", "NSBeep": "v", "NSLog": "v@",
        "strlen": "Q*", "abs": "ii", "labs": "qq", "sqrt": "dd", "pow": "ddd", "floor": "dd", "ceil": "dd",
        "sin": "dd", "cos": "dd", "tan": "dd", "exp": "dd", "log": "dd", "fabs": "dd", "getpid": "i", "getppid": "i",
        "rand": "i", "srand": "vI", "arc4random": "I", "arc4random_uniform": "II", "getenv": "**", "puts": "i*",
        "usleep": "iI", "sleep": "II", "time": "q^q", "atoi": "i*", "atof": "d*", "printf": "i*",
    ]
}

extension STBridge {
    /// Looks up (and caches) a C function. `types` overrides the built-in table.
    func cFunction(_ name: String, types: String?) throws -> STCFunction {
        if types == nil, let f = cFunctions[name] { return f }
        // Order: explicit types, the built-in table, then the SDK metadata.
        let meta = STAPIMetadata.shared.entry(name).flatMap { $0.kind == .function ? $0 : nil }
        guard let t = types ?? CFunctionTable.types[name] ?? meta?.payload else {
            throw interp.makeError(STRuntimeError.self, "no type information for C function '\(name)'; use sys cFunction: '\(name)' types: '<encoding>'")
        }
        guard let fn = st_inline_function(name) ?? st_dlsym(name) else {
            if let m = meta, m.isInline {
                throw interp.makeError(STRuntimeError.self, "C function '\(name)' not found: \(m.framework) declares it inline in its headers, so there is no symbol to call")
            }
            let fw = meta.map { $0.framework } ?? "AppKit"
            throw interp.makeError(STRuntimeError.self, "C function '\(name)' not found (is its framework loaded? try sys import: '\(fw)')")
        }
        let f: STCFunction
        do { f = try STCFunction(name: name, types: t, fn: fn) } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, "C function '\(name)' types '\(t)': \(e.message)")
        }
        if let m = meta {
            f.blockSignatures = m.blockSignatures
            f.fixedArgumentsOnly = types == nil && m.isVariadic && f.variadic == nil
        }
        cFunctions[name] = f
        return f
    }

    /// A C function usable by bare name: declared with `sys cFunction:types:`, in the built-in table,
    /// or in the SDK metadata.
    func knownCFunction(_ name: String) throws -> STCFunction? {
        if let f = cFunctions[name] { return f }
        if CFunctionTable.types[name] != nil { return try cFunction(name, types: nil) }
        if STAPIMetadata.shared.entry(name)?.kind == .function { return try cFunction(name, types: nil) }
        return nil
    }

    func callC(_ f: STCFunction, _ args: [AnyObject?]) throws -> AnyObject? {
        for t in [f.ret] + f.args {
            if let r = TypeEncoding.unsupportedReason(t) {
                throw interp.makeError(STTypeMismatch.self, "C function \(f.name) uses an unsupported type (\(r))")
            }
            if case .pointer(.unsupported(let w)) = t, w == "function pointer" {
                throw interp.makeError(STTypeMismatch.self, "C function \(f.name) uses an unsupported type (function pointer)")
            }
        }
        let state = CallState(interp, what: f.name)
        defer { state.cleanup() }
        state.blockSignatures = f.blockSignatures
        generalPathCalls += 1
        if let v = f.variadic {
            let nFixed = f.args.count
            guard args.count >= nFixed else {
                throw interp.makeError(STRuntimeError.self, "\(f.name) expects at least \(nFixed) argument(s)")
            }
            let (types, values) = try variadicArguments(v, name: f.name, fixedTypes: f.args,
                                                        fixed: Array(args[..<nFixed]), extras: Array(args[nFixed...]))
            let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: max(types.count, 1))
            let cif = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
            defer { atypes.deallocate(); cif.deallocate() }
            for (i, t) in types.enumerated() { atypes[i] = try TypeEncoding.ffiType(t) }
            guard st_ffi_prep_cif_var(cif, UInt32(nFixed), UInt32(types.count), try TypeEncoding.ffiType(f.ret), atypes) == 0 else {
                throw interp.makeError(STRuntimeError.self, "ffi_prep_cif_var failed for \(f.name)")
            }
            return try ffiInvoke(cif: cif, fn: f.fn, prefixCount: 0, prefix: { [] }, types: types, values: values,
                                 ret: f.ret, state: state, selName: f.name, errorIndex: nil, retained: false, boolForChar: false)
        }
        if f.fixedArgumentsOnly && args.count > f.args.count {
            throw interp.makeError(STRuntimeError.self, "C function \(f.name) is variadic; s-talk can pass only its \(f.args.count) fixed argument(s) (extra arguments work for NSLog and printf)")
        }
        guard args.count == f.args.count else {
            throw interp.makeError(STRuntimeError.self, "C function \(f.name) expects \(f.args.count) argument(s) but got \(args.count)")
        }
        let cif: UnsafeMutablePointer<ffi_cif>
        do { cif = try f.preparedCif() } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, "C function \(f.name): \(e.message)")
        }
        return try ffiInvoke(cif: cif, fn: f.fn, prefixCount: 0, prefix: { [] }, types: f.args, values: args,
                             ret: f.ret, state: state, selName: f.name, errorIndex: nil, retained: false, boolForChar: false)
    }
}
