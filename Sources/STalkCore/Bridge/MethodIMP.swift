import Foundation
import STShim

/// The IMP of one Smalltalk method in the ObjC runtime: a libffi closure built from the method's type encoding.
/// Every call looks the method up in the Smalltalk method table, so redefinition is a table swap.
/// If the method was removed, the call is forwarded to the superclass implementation.
final class MethodTrampoline {
    unowned let info: STClassInfo
    let selector: String
    let sel: Selector
    let isMeta: Bool
    let types: String
    let ret: STType
    let args: [STType]
    let family: OwnershipFamily
    private let cif = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
    private var closure: UnsafeMutableRawPointer?
    private(set) var code: UnsafeMutableRawPointer!
    /// The IMP this trampoline replaced (extension of an existing ObjC method); restored when the method is removed.
    var originalIMP: IMP?

    init(info: STClassInfo, selector: String, isMeta: Bool, types: String) throws {
        self.info = info; self.selector = selector; self.isMeta = isMeta; self.types = types
        sel = NSSelectorFromString(selector)
        let sig = try TypeEncoding.parseSignature(types)
        ret = sig[0]
        args = Array(sig[3...])
        family = ret.isObject ? CallPlan.family(selector) : .none
        let n = args.count + 2
        let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: n)
        atypes[0] = st_ffi_type(CChar(UInt8(ascii: "@")))
        atypes[1] = st_ffi_type(CChar(UInt8(ascii: ":")))
        for (i, t) in args.enumerated() { atypes[i + 2] = try TypeEncoding.ffiType(t) }
        guard st_ffi_prep_cif(cif, UInt32(n), try TypeEncoding.ffiType(ret), atypes) == 0 else {
            throw TypeError(message: "ffi_prep_cif failed for '\(types)'")
        }
        var c: UnsafeMutableRawPointer? = nil
        closure = st_closure_create(cif, methodClosureEntry, Unmanaged.passUnretained(self).toOpaque(), &c)
        guard closure != nil, let entry = c else { throw TypeError(message: "could not allocate an ffi closure") }
        code = entry
    }

    var imp: IMP { IMP(code) }
    private var retSize: Int { max(TypeEncoding.layout(ret).size, 8) }

    private func zero(_ retp: UnsafeMutableRawPointer) { retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize) }

    func handle(_ retp: UnsafeMutableRawPointer, _ argp: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
        guard let I = info.interpreter, let selfRaw = argp[0]!.load(as: UnsafeMutableRawPointer?.self) else {
            if family == .initFamily, let r = argp[0]!.load(as: UnsafeMutableRawPointer?.self) { st_release(r) }
            zero(retp); return
        }
        if !st_is_main_thread() { handleOffMain(I, selfRaw, retp, argp); return }
        // init consumes self: hold the +1 reference in Swift (released when this call ends).
        let receiver: AnyObject = family == .initFamily ? Unmanaged<AnyObject>.fromOpaque(selfRaw).takeRetainedValue()
                                                         : Unmanaged<AnyObject>.fromOpaque(selfRaw).takeUnretainedValue()
        if I.pendingUnwind != nil { zero(retp); return }
        let table = isMeta ? info.classMethods : info.instanceMethods
        guard let m = table[selector] else { forwardToSuper(I, receiver, retp, argp); return }
        var vals: [AnyObject?] = []
        do {
            for i in 0..<args.count { vals.append(try Convert.load(args[i], from: argp[i + 2]!, interp: I)) }
        } catch {
            zero(retp); I.callbackFailed(error); return
        }
        run(I, m, receiver, vals, retp)
    }

    private func run(_ I: STInterpreter, _ m: STMethod, _ receiver: AnyObject, _ vals: [AnyObject?], _ retp: UnsafeMutableRawPointer?) {
        var result: AnyObject? = nil
        var ok = I.pendingUnwind == nil
        if ok {
            let entry = I.callbackEnter()
            defer { I.callbackLeave(entry) }
            autoreleasepool {
                do { result = try I.invokeMethod(m, receiver, vals) } catch {
                    ok = false
                    I.callbackFailed(error)
                }
            }
        }
        guard let rp = retp else { return }
        zero(rp)
        if !ok || ret.isVoid { return }
        if family != .none {
            // init / new / copy / mutableCopy / alloc families return +1.
            if let r = result {
                if case .klass = ret, !object_isClass(r) { I.callbackFailed(returnMismatch(I, r)); return }
                rp.storeBytes(of: Unmanaged.passRetained(r).toOpaque(), as: UnsafeMutableRawPointer.self)
            }
            return
        }
        let st = CallState(I, what: "result of \(isMeta ? "+" : "-")[\(info.name) \(selector)] (declared \(ret.displayName))")
        defer { st.cleanup() }
        do { try Convert.storeClosureReturn(result, as: ret, to: rp, state: st) } catch {
            zero(rp)
            I.callbackFailed(error)
        }
    }

    private func returnMismatch(_ I: STInterpreter, _ v: AnyObject?) -> STError {
        I.makeError(STTypeMismatch.self, "result of [\(info.name) \(selector)] expects \(ret.displayName) but got \(I.printString(v))")
    }

    /// The Smalltalk method was removed: call the superclass implementation with the same arguments.
    private func forwardToSuper(_ I: STInterpreter, _ receiver: AnyObject, _ retp: UnsafeMutableRawPointer,
                                _ argp: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
        let defining: AnyClass = isMeta ? object_getClass(info.cls)! : info.cls
        guard let sup = class_getSuperclass(defining), class_respondsToSelector(sup, sel) else {
            zero(retp)
            I.callbackFailed(I.makeError(STMessageNotUnderstood.self, "\(I.printString(receiver)) does not understand #\(selector) (its Smalltalk method was removed)"))
            return
        }
        let n = args.count + 2
        let sp = UnsafeMutableRawPointer.allocate(byteCount: 16, alignment: 16)
        let spp = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
        let av = UnsafeMutablePointer<UnsafeMutableRawPointer?>.allocate(capacity: n)
        defer { sp.deallocate(); spp.deallocate(); av.deallocate() }
        if family == .initFamily { _ = Unmanaged.passRetained(receiver) }
        sp.storeBytes(of: Unmanaged.passUnretained(receiver).toOpaque(), as: UnsafeMutableRawPointer.self)
        (sp + 8).storeBytes(of: Unmanaged.passUnretained(sup as AnyObject).toOpaque(), as: UnsafeMutableRawPointer.self)
        spp.storeBytes(of: sp, as: UnsafeMutableRawPointer.self)
        av[0] = spp
        for i in 1..<n { av[i] = argp[i] }
        var exc: UnsafeMutableRawPointer? = nil
        st_ffi_call(cif, st_msgSendSuper_fn(), retp, av, &exc)
        if let e = exc {
            zero(retp)
            I.callbackFailed(I.makeObjCError(Unmanaged<AnyObject>.fromOpaque(e).takeRetainedValue()))
        }
    }

    /// Calls from other threads run on the main thread (void: asynchronously; otherwise synchronously,
    /// unless the main thread is blocked in the foreign call that caused this one).
    private func handleOffMain(_ I: STInterpreter, _ selfRaw: UnsafeMutableRawPointer, _ retp: UnsafeMutableRawPointer,
                               _ argp: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
        let receiver: AnyObject = family == .initFamily ? Unmanaged<AnyObject>.fromOpaque(selfRaw).takeRetainedValue()
                                                         : Unmanaged<AnyObject>.fromOpaque(selfRaw).takeUnretainedValue()
        var vals: [AnyObject?] = []
        for i in 0..<args.count {
            switch args[i] {
            case .pointer, .array, .sel: vals.append(nil)
            default: vals.append(try? Convert.load(args[i], from: argp[i + 2]!, interp: I))
            }
        }
        let name = selector
        if ret.isVoid {
            DispatchQueue.main.async {
                guard let m = (self.isMeta ? self.info.classMethods : self.info.instanceMethods)[name] else { return }
                self.run(I, m, receiver, vals, nil)
            }
            zero(retp)
            return
        }
        if st_foreign_depth() > 0 { zero(retp); st_dropped_callback(); return }
        DispatchQueue.main.sync {
            I.warningHandler("-[\(self.info.name) \(name)] was called off the main thread; ran it synchronously on the main thread")
            guard let m = (self.isMeta ? self.info.classMethods : self.info.instanceMethods)[name] else { self.zero(retp); return }
            self.run(I, m, receiver, vals, retp)
        }
    }
}

private let methodClosureEntry: st_closure_fn = { _, ret, args, user in
    let tr = Unmanaged<MethodTrampoline>.fromOpaque(user!).takeUnretainedValue()
    tr.handle(ret, args)
}
