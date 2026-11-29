import Foundation
import STShim

enum OwnershipFamily { case none, retained, initFamily }

enum FastKind { case none, o, oO, oOO, oQ, oq, v, vO, B, q, Q, d }

/// Cached description of how to send one selector to instances of one class.
final class CallPlan {
    let selName: String
    let sel: Selector
    let types: String
    let ret: STType
    let args: [STType]
    let unsupported: String?
    let family: OwnershipFamily
    let fast: FastKind
    let errorIndex: Int?
    let variadic: VariadicKind?
    let blockSignatures: [Int: String]
    let fn: UnsafeMutableRawPointer
    private(set) var cif: UnsafeMutablePointer<ffi_cif>?

    init(selName: String, types: String, receiver: AnyObject) throws {
        self.selName = selName
        sel = NSSelectorFromString(selName)
        self.types = types
        let sig = try TypeEncoding.parseSignature(types)
        guard sig.count >= 3 else { throw TypeError(message: "method signature '\(types)' is too short") }
        ret = sig[0]
        args = Array(sig[3...])
        var why: String? = nil
        for t in [ret] + args {
            if let r = TypeEncoding.unsupportedReason(t) { why = r; break }
            if case .pointer(.unsupported(let w)) = t, w == "function pointer" { why = w; break }
        }
        unsupported = why
        variadic = Variadic.methods[selName]
        family = ret.isObject ? CallPlan.family(selName) : .none
        if let last = args.last, case .pointer(.object) = last, selName.lowercased().hasSuffix("error:") {
            errorIndex = args.count - 1
        } else {
            errorIndex = nil
        }
        blockSignatures = BlockMetadata.signatures(selName, receiver: receiver, args: args)
        var fk = FastKind.none
        if why == nil && variadic == nil && errorIndex == nil {
            switch (ret, args.count) {
            case (.object, 0), (.klass, 0): fk = .o
            case (.object, 1): if case .object = args[0] { fk = .oO } else if case .ulonglong = args[0] { fk = .oQ } else if case .longlong = args[0] { fk = .oq }
            case (.object, 2): if case .object = args[0], case .object = args[1] { fk = .oOO }
            case (.void, 0): fk = .v
            case (.void, 1): if case .object = args[0] { fk = .vO }
            case (.bool, 0): fk = .B
            case (.longlong, 0): fk = .q
            case (.ulonglong, 0): fk = .Q
            case (.double, 0): fk = .d
            default: break
            }
        }
        fast = fk
        var f = st_msgSend_fn()
        if why == nil && variadic == nil {
            let n = args.count + 2
            let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: n)
            atypes[0] = st_ffi_type(CChar(UInt8(ascii: "@")))
            atypes[1] = st_ffi_type(CChar(UInt8(ascii: ":")))
            for (i, t) in args.enumerated() { atypes[i + 2] = try TypeEncoding.ffiType(t) }
            let rt = try TypeEncoding.ffiType(ret)
            let c = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
            guard st_ffi_prep_cif(c, UInt32(n), rt, atypes) == 0 else { throw TypeError(message: "ffi_prep_cif failed for '\(types)'") }
            cif = c
            if st_needs_stret(rt), let s = st_msgSend_stret_fn() { f = s }
        }
        fn = f
    }

    /// Clang's method families: alloc/new/copy/mutableCopy return +1; init consumes self and returns +1.
    static func family(_ sel: String) -> OwnershipFamily {
        var s = Substring(sel)
        while s.first == "_" { s = s.dropFirst() }
        func starts(_ w: String) -> Bool {
            guard s.hasPrefix(w) else { return false }
            if s.count == w.count { return true }
            let next = s[s.index(s.startIndex, offsetBy: w.count)]
            return !next.isLowercase
        }
        if starts("init") { return .initFamily }
        if starts("alloc") || starts("new") || starts("copy") || starts("mutableCopy") { return .retained }
        return .none
    }
}

#if arch(x86_64)
let charReturnIsBool = true   // BOOL is `signed char` on x86_64
#else
let charReturnIsBool = false  // BOOL is `bool` (B) on arm64
#endif

/// Bridge between Smalltalk values and the ObjC runtime / C functions via libffi.
public final class STBridge {
    static let notUnderstood = NSObject()
    unowned let interp: STInterpreter
    /// When false every send uses the general libffi path (for comparison tests).
    public var fastPathEnabled = true
    public internal(set) var fastPathCalls = 0
    public internal(set) var generalPathCalls = 0

    private struct PlanKey: Hashable { let cls: ObjectIdentifier; let sel: String }
    private var plans: [PlanKey: CallPlan] = [:]
    private var superPlans: [PlanKey: CallPlan] = [:]
    private var directSites: [String: SendSite] = [:]
    var trampolines: [String: BlockTrampoline] = [:]
    var cFunctions: [String: STCFunction] = [:]
    /// Resolved API constants by name; `.some(nil)` = the metadata has no such constant.
    var apiConstants: [String: AnyObject??] = [:]
    private lazy var uncreatable: Set<ObjectIdentifier> = [
        ObjectIdentifier(STBlock.self), ObjectIdentifier(STCFunction.self), ObjectIdentifier(STContextRef.self),
        ObjectIdentifier(STUndefinedObject.self),
    ]

    init(_ interp: STInterpreter) { self.interp = interp }

    static func defaultBlockSignature(_ n: Int) -> String { "@@?" + String(repeating: "@", count: n) }

    // MARK: sending

    func send(_ obj: AnyObject, _ args: [AnyObject?], _ site: SendSite) throws -> AnyObject? {
        guard let cls = object_getClass(obj) else { return STBridge.notUnderstood }
        if let pc = site.planClass, pc === cls, let p = site.plan { return try invoke(p, obj, args) }
        if object_isClass(obj), uncreatable.contains(ObjectIdentifier(obj)),
           ["new", "alloc", "allocWithZone:"].contains(site.selector) {
            throw interp.makeError(STRuntimeError.self, "\(NSStringFromClass(asClass(obj))) instances cannot be created with #\(site.selector)")
        }
        if let p = try plan(obj, cls, site.selector) {
            site.planClass = cls
            site.plan = p
            return try invoke(p, obj, args)
        }
        // Variadic extension: `stringWithFormat:with:with:` -> stringWithFormat: plus two extra arguments.
        var base = site.selector, extra = 0
        while base.hasSuffix(":with:") { base = String(base.dropLast(5)); extra += 1 }
        if extra > 0, Variadic.methods[base] != nil, let p = try plan(obj, cls, base) {
            let nFixed = args.count - extra
            return try invoke(p, obj, Array(args[..<nFixed]), extras: Array(args[nFixed...]))
        }
        return STBridge.notUnderstood
    }

    /// Sends through the ObjC runtime only (no primitives, no Smalltalk method table).
    func sendDirect(_ obj: AnyObject, _ selector: String, _ args: [AnyObject?]) throws -> AnyObject? {
        let site: SendSite
        if let s = directSites[selector] { site = s } else { site = SendSite(selector); directSites[selector] = site }
        let v = try send(obj, args, site)
        if let x = v, x === STBridge.notUnderstood { throw interp.dnu(obj, selector) }
        return v
    }

    /// `super` send to the ObjC implementation in `sup` (a class, or a metaclass for class-side methods).
    func sendSuper(_ obj: AnyObject, _ sup: AnyClass, _ args: [AnyObject?], _ selName: String) throws -> AnyObject? {
        let key = PlanKey(cls: ObjectIdentifier(sup), sel: selName)
        let plan: CallPlan
        if let p = superPlans[key] { plan = p } else {
            let sel = NSSelectorFromString(selName)
            guard let m = class_getInstanceMethod(sup, sel), let t = method_getTypeEncoding(m) else { throw interp.dnu(obj, selName) }
            let types = String(cString: t)
            do { plan = try CallPlan(selName: selName, types: types, receiver: obj) } catch let e as TypeError {
                throw interp.makeError(STTypeMismatch.self, "cannot call super #\(selName) (\(types)): \(e.message)")
            }
            superPlans[key] = plan
        }
        if let u = plan.unsupported {
            throw interp.makeError(STTypeMismatch.self, "cannot send super #\(plan.selName): its signature '\(plan.types)' uses an unsupported type (\(u))")
        }
        if plan.variadic != nil { throw interp.makeError(STRuntimeError.self, "super sends of variadic methods are not supported") }
        guard args.count == plan.args.count, let cif = plan.cif else {
            throw interp.makeError(STRuntimeError.self, "#\(plan.selName) expects \(plan.args.count) arguments but got \(args.count)")
        }
        generalPathCalls += 1
        let state = CallState(interp, what: "super #\(plan.selName)")
        defer { state.cleanup() }
        state.blockSignatures = plan.blockSignatures
        let isInit = plan.family == .initFamily
        // struct objc_super { id receiver; Class super_class; }
        let sp = UnsafeMutableRawPointer.allocate(byteCount: max(16, st_objc_super_size()), alignment: 16)
        defer { sp.deallocate() }
        sp.storeBytes(of: Unmanaged.passUnretained(obj).toOpaque(), as: UnsafeMutableRawPointer.self)
        (sp + 8).storeBytes(of: Unmanaged.passUnretained(sup as AnyObject).toOpaque(), as: UnsafeMutableRawPointer.self)
        var fn = st_msgSendSuper_fn()
        if plan.fn != st_msgSend_fn(), let s = st_msgSendSuper_stret_fn() { fn = s }
        let selRaw = unsafeBitCast(plan.sel, to: UnsafeMutableRawPointer.self)
        return try ffiInvoke(cif: cif, fn: fn, prefixCount: 2,
                             prefix: {
                                 if isInit { _ = Unmanaged.passRetained(obj) }  // init consumes the receiver
                                 return [sp, selRaw]
                             },
                             types: plan.args, values: args, ret: plan.ret, state: state, selName: plan.selName,
                             errorIndex: plan.errorIndex, retained: plan.family != .none, boolForChar: charReturnIsBool)
    }

    /// Drops cached call plans for a class (its methods changed).
    func invalidatePlans() { plans.removeAll(); superPlans.removeAll() }

    private func plan(_ obj: AnyObject, _ cls: AnyClass, _ selName: String) throws -> CallPlan? {
        let key = PlanKey(cls: ObjectIdentifier(cls), sel: selName)
        if let p = plans[key] { return p }
        let sel = NSSelectorFromString(selName)
        let raw = Unmanaged.passUnretained(obj).toOpaque()
        guard class_respondsToSelector(cls, sel) || st_responds(raw, sel) else { return nil }
        guard let t = st_method_types(raw, sel) else {
            throw interp.makeError(STTypeMismatch.self, "no type information available for #\(selName)")
        }
        let types = String(cString: t)
        let p: CallPlan
        do {
            p = try CallPlan(selName: selName, types: types, receiver: obj)
        } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, "cannot call #\(selName) (\(types)): \(e.message)")
        }
        plans[key] = p
        return p
    }

    func invoke(_ plan: CallPlan, _ obj: AnyObject, _ args: [AnyObject?], extras: [AnyObject?]? = nil) throws -> AnyObject? {
        if let u = plan.unsupported {
            throw interp.makeError(STTypeMismatch.self, "cannot send #\(plan.selName): its signature '\(plan.types)' uses an unsupported type (\(u))")
        }
        if plan.variadic != nil { return try invokeVariadic(plan, obj, args, extras ?? []) }
        guard args.count == plan.args.count else {
            throw interp.makeError(STRuntimeError.self, "#\(plan.selName) expects \(plan.args.count) arguments but got \(args.count)")
        }
        if fastPathEnabled && plan.fast != .none, let r = try fastCall(plan, obj, args) { return r }
        generalPathCalls += 1
        let state = CallState(interp, what: "#\(plan.selName)")
        defer { state.cleanup() }
        state.blockSignatures = plan.blockSignatures
        let isInit = plan.family == .initFamily
        let selRaw = unsafeBitCast(plan.sel, to: UnsafeMutableRawPointer.self)
        return try ffiInvoke(cif: plan.cif!, fn: plan.fn, prefixCount: 2,
                             prefix: { [isInit ? Unmanaged.passRetained(obj).toOpaque() : Unmanaged.passUnretained(obj).toOpaque(), selRaw] },
                             types: plan.args, values: args, ret: plan.ret, state: state, selName: plan.selName,
                             errorIndex: plan.errorIndex, retained: plan.family != .none, boolForChar: charReturnIsBool)
    }

    /// Typed shim functions for common signatures. Returns nil (as outer optional) to decline.
    private func fastCall(_ plan: CallPlan, _ obj: AnyObject, _ args: [AnyObject?]) throws -> AnyObject?? {
        var qArg: Int64 = 0
        if plan.fast == .oQ || plan.fast == .oq {
            guard let i = intValue(args[0]), !isBoolean(args[0]), plan.fast == .oq || i >= 0 else { return nil }
            qArg = i
        }
        let r = plan.family == .initFamily ? Unmanaged.passRetained(obj).toOpaque() : Unmanaged.passUnretained(obj).toOpaque()
        let retained = plan.family != .none
        func a(_ i: Int) -> UnsafeMutableRawPointer? { args[i].map { Unmanaged.passUnretained($0).toOpaque() } }
        func o(_ p: UnsafeMutableRawPointer?) -> AnyObject? {
            guard let p = p else { return nil }
            return retained ? Unmanaged<AnyObject>.fromOpaque(p).takeRetainedValue() : Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
        }
        var exc: UnsafeMutableRawPointer? = nil
        let s = plan.sel
        var rawObj: UnsafeMutableRawPointer? = nil
        var result: AnyObject? = nil
        interp.foreignEnter()
        switch plan.fast {
        case .o: rawObj = st_send_o(r, s, &exc)
        case .oO: rawObj = st_send_o_o(r, s, a(0), &exc)
        case .oOO: rawObj = st_send_o_oo(r, s, a(0), a(1), &exc)
        case .oQ, .oq: rawObj = st_send_o_q(r, s, qArg, &exc)
        case .v: st_send_v(r, s, &exc)
        case .vO: st_send_v_o(r, s, a(0), &exc)
        case .B: result = stBool(st_send_B(r, s, &exc))
        case .q: result = makeInt(st_send_q(r, s, &exc))
        case .Q:
            let u = UInt64(bitPattern: st_send_q(r, s, &exc))
            result = u > UInt64(Int64.max) ? makeDouble(Double(u)) : makeInt(Int64(u))
        case .d: result = makeDouble(st_send_d(r, s, &exc))
        case .none: interp.foreignDepth -= 1; st_foreign_leave(); return nil
        }
        do { try interp.foreignLeave() } catch {
            if let e = exc { Unmanaged<AnyObject>.fromOpaque(e).release() }
            if retained, let p = rawObj { Unmanaged<AnyObject>.fromOpaque(p).release() }
            throw error
        }
        if let e = exc { throw interp.makeObjCError(Unmanaged<AnyObject>.fromOpaque(e).takeRetainedValue()) }
        try checkDroppedCallbacks(plan.selName)
        switch plan.fast {
        case .o, .oO, .oOO, .oQ, .oq: result = o(rawObj)
        default: break
        }
        fastPathCalls += 1
        return .some(result)
    }

    private func invokeVariadic(_ plan: CallPlan, _ obj: AnyObject, _ fixed: [AnyObject?], _ extras: [AnyObject?]) throws -> AnyObject? {
        guard fixed.count == plan.args.count else {
            throw interp.makeError(STRuntimeError.self, "#\(plan.selName) expects \(plan.args.count) fixed arguments but got \(fixed.count)")
        }
        let (types, values) = try variadicArguments(plan.variadic!, name: "#\(plan.selName)", fixedTypes: plan.args, fixed: fixed, extras: extras)
        let n = types.count + 2
        let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: n)
        let cif = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
        defer { atypes.deallocate(); cif.deallocate() }
        atypes[0] = st_ffi_type(CChar(UInt8(ascii: "@")))
        atypes[1] = st_ffi_type(CChar(UInt8(ascii: ":")))
        for (i, t) in types.enumerated() { atypes[i + 2] = try TypeEncoding.ffiType(t) }
        guard st_ffi_prep_cif_var(cif, UInt32(plan.args.count + 2), UInt32(n), try TypeEncoding.ffiType(plan.ret), atypes) == 0 else {
            throw interp.makeError(STRuntimeError.self, "ffi_prep_cif_var failed for #\(plan.selName)")
        }
        generalPathCalls += 1
        let state = CallState(interp, what: "#\(plan.selName)")
        defer { state.cleanup() }
        let isInit = plan.family == .initFamily
        let selRaw = unsafeBitCast(plan.sel, to: UnsafeMutableRawPointer.self)
        return try ffiInvoke(cif: cif, fn: plan.fn, prefixCount: 2,
                             prefix: { [isInit ? Unmanaged.passRetained(obj).toOpaque() : Unmanaged.passUnretained(obj).toOpaque(), selRaw] },
                             types: types, values: values, ret: plan.ret, state: state, selName: plan.selName,
                             errorIndex: nil, retained: plan.family != .none, boolForChar: charReturnIsBool)
    }

    /// Raises if block callbacks with a return value arrived on background threads during the call
    /// (they cannot run while the main thread is blocked in that call, so its result is unreliable).
    func checkDroppedCallbacks(_ name: String) throws {
        // Only the outermost foreign call reports (nested calls run inside main-thread callbacks).
        guard st_foreign_depth() == 0 else { return }
        let n = st_dropped_callbacks_take()
        if n > 0 {
            throw interp.makeError(STRuntimeError.self, "\(n) block callback(s) with a return value arrived on background threads during \(name) and could not run on the main thread; concurrent options are not supported for non-void blocks")
        }
    }

    /// Fixed + extra argument types and values for a variadic call.
    func variadicArguments(_ kind: VariadicKind, name: String, fixedTypes: [STType], fixed: [AnyObject?], extras: [AnyObject?]) throws -> ([STType], [AnyObject?]) {
        switch kind {
        case .format(let idx):
            guard idx < fixed.count, let fmt = fixed[idx] as? String else {
                throw interp.makeError(STTypeMismatch.self, "\(name): the format argument must be a String")
            }
            let kinds: [STType]
            do { kinds = try Variadic.formatTypes(fmt) } catch let e as TypeError {
                throw interp.makeError(STTypeMismatch.self, "\(name): \(e.message)")
            }
            guard kinds.count == extras.count else {
                throw interp.makeError(STRuntimeError.self, "\(name): format '\(fmt)' expects \(kinds.count) argument(s) but \(extras.count) were given (pass them with with:)")
            }
            return (fixedTypes + kinds, fixed + extras)
        case .nilTerminated:
            if extras.contains(where: { $0 == nil }) {
                throw interp.makeError(STTypeMismatch.self, "\(name): nil cannot be passed in a nil-terminated argument list")
            }
            if fixed.contains(where: { $0 == nil }) && !extras.isEmpty {
                throw interp.makeError(STTypeMismatch.self, "\(name): nil cannot be passed in a nil-terminated argument list")
            }
            let extraTypes = [STType](repeating: .object, count: extras.count + 1)
            return (fixedTypes + extraTypes, fixed + extras + [nil])
        }
    }

    /// Performs one libffi call. `prefix` supplies leading pointer-sized arguments (receiver, SEL);
    /// it is evaluated after all other arguments converted successfully.
    func ffiInvoke(cif: UnsafeMutablePointer<ffi_cif>, fn: UnsafeMutableRawPointer, prefixCount: Int,
                   prefix: () -> [UnsafeMutableRawPointer?], types: [STType], values: [AnyObject?], ret: STType,
                   state: CallState, selName: String, errorIndex: Int?, retained: Bool, boolForChar: Bool) throws -> AnyObject? {
        var offsets: [Int] = []
        offsets.reserveCapacity(prefixCount + types.count)
        var off = 0
        for _ in 0..<prefixCount { offsets.append(off); off += 8 }
        for t in types {
            let l = TypeEncoding.layout(t)
            let a = max(l.align, 8)
            off = (off + a - 1) / a * a
            offsets.append(off)
            off += max(l.size, 8)
        }
        let errOff = off
        off += 8
        off = (off + 15) / 16 * 16
        let retOff = off
        off += max(TypeEncoding.layout(ret).size, 16)
        let total = prefixCount + types.count
        return try withUnsafeTemporaryAllocation(byteCount: off, alignment: 16) { raw -> AnyObject? in
            let base = raw.baseAddress!
            return try withUnsafeTemporaryAllocation(of: UnsafeMutableRawPointer?.self, capacity: max(total, 1)) { av -> AnyObject? in
                var errorSlot: UnsafeMutableRawPointer? = nil
                for (i, t) in types.enumerated() {
                    let p = base + offsets[prefixCount + i]
                    av[prefixCount + i] = p
                    if i == errorIndex && values[i] == nil {
                        let slot = base + errOff
                        slot.storeBytes(of: nil as UnsafeMutableRawPointer?, as: UnsafeMutableRawPointer?.self)
                        p.storeBytes(of: slot, as: UnsafeMutableRawPointer.self)
                        errorSlot = slot
                        continue
                    }
                    state.what = "argument \(i + 1) of \(selName.contains(":") || prefixCount == 2 ? "#" : "")\(selName)"
                    try Convert.store(values[i], as: t, to: p, state: state, argIndex: i)
                }
                let pre = prefix()
                for k in 0..<prefixCount {
                    let p = base + offsets[k]
                    p.storeBytes(of: pre[k], as: UnsafeMutableRawPointer?.self)
                    av[k] = p
                }
                var exc: UnsafeMutableRawPointer? = nil
                let rp = base + retOff
                interp.foreignEnter()
                st_ffi_call(cif, fn, rp, av.baseAddress, &exc)
                do { try interp.foreignLeave() } catch {
                    if let e = exc { Unmanaged<AnyObject>.fromOpaque(e).release() }
                    if retained, ret.isObject, exc == nil, let o = rp.load(as: UnsafeRawPointer?.self) {
                        Unmanaged<AnyObject>.fromOpaque(o).release()
                    }
                    throw error
                }
                if let e = exc { throw interp.makeObjCError(Unmanaged<AnyObject>.fromOpaque(e).takeRetainedValue()) }
                try checkDroppedCallbacks(selName)
                try state.writeBackRefs()
                let result: AnyObject?
                if ret.isObject {
                    if let o = rp.load(as: UnsafeRawPointer?.self) {
                        result = retained ? Unmanaged<AnyObject>.fromOpaque(o).takeRetainedValue()
                                          : Unmanaged<AnyObject>.fromOpaque(o).takeUnretainedValue()
                    } else {
                        result = nil
                    }
                } else {
                    result = try Convert.load(ret, from: rp, interp: interp, boolForChar: boolForChar)
                }
                if let slot = errorSlot, (ret.isObject && result == nil) || result === stFalse,
                   let ep = slot.load(as: UnsafeRawPointer?.self) {
                    let err = Unmanaged<NSError>.fromOpaque(ep).takeUnretainedValue()
                    throw interp.makeError(STCocoaError.self, "\(err.localizedDescription) (\(err.domain) code \(err.code))") { $0.nsError = err }
                }
                return result
            }
        }
    }
}
