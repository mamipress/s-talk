import Foundation
import STShim

/// Block signatures of block-taking methods (signature of the block, keyed by selector).
/// The SDK metadata (`STAPIMetadata`) is consulted first; the tables below are the fallback.
/// Entries with a class name apply only to receivers of that class (checked first).
enum BlockMetadata {
    private static let classSpecific: [(String, String, [Int: String])] = [
        ("NSSet", "enumerateObjectsUsingBlock:", [0: "v@?@^B"]),
        ("NSSet", "enumerateObjectsWithOptions:usingBlock:", [1: "v@?@^B"]),
        ("NSSet", "objectsPassingTest:", [0: "B@?@^B"]),
        ("NSIndexSet", "enumerateIndexesUsingBlock:", [0: "v@?Q^B"]),
    ]
    private static let general: [String: [Int: String]] = [
        "enumerateObjectsUsingBlock:": [0: "v@?@Q^B"],
        "enumerateObjectsWithOptions:usingBlock:": [1: "v@?@Q^B"],
        "enumerateObjectsAtIndexes:options:usingBlock:": [2: "v@?@Q^B"],
        "enumerateKeysAndObjectsUsingBlock:": [0: "v@?@@^B"],
        "enumerateKeysAndObjectsWithOptions:usingBlock:": [1: "v@?@@^B"],
        "sortedArrayUsingComparator:": [0: "q@?@@"],
        "sortUsingComparator:": [0: "q@?@@"],
        "sortedArrayWithOptions:usingComparator:": [1: "q@?@@"],
        "sortWithOptions:usingComparator:": [1: "q@?@@"],
        "keysSortedByValueUsingComparator:": [0: "q@?@@"],
        "indexOfObject:inSortedRange:options:usingComparator:": [3: "q@?@@"],
        "indexOfObjectPassingTest:": [0: "B@?@Q^B"],
        "indexesOfObjectsPassingTest:": [0: "B@?@Q^B"],
        "indexOfObjectWithOptions:passingTest:": [1: "B@?@Q^B"],
        "keysOfEntriesPassingTest:": [0: "B@?@@^B"],
        "enumerateLinesUsingBlock:": [0: "v@?@^B"],
        "enumerateSubstringsInRange:options:usingBlock:": [2: "v@?@{_NSRange=QQ}{_NSRange=QQ}^B"],
        "enumerateIndexesUsingBlock:": [0: "v@?Q^B"],
        "enumerateRangesUsingBlock:": [0: "v@?{_NSRange=QQ}^B"],
        "predicateWithBlock:": [0: "B@?@@"],
        "scheduledTimerWithTimeInterval:repeats:block:": [2: "v@?@"],
        "timerWithTimeInterval:repeats:block:": [2: "v@?@"],
        "addOperationWithBlock:": [0: "v@?"],
        "blockOperationWithBlock:": [0: "v@?"],
        "addObserverForName:object:queue:usingBlock:": [3: "v@?@"],
        "detachNewThreadWithBlock:": [0: "v@?"],
        "dataTaskWithURL:completionHandler:": [1: "v@?@@@"],
        "dataTaskWithRequest:completionHandler:": [1: "v@?@@@"],
        "beginWithCompletionHandler:": [0: "v@?q"],
        "beginSheetModalForWindow:completionHandler:": [1: "v@?q"],
        "runAnimationGroup:completionHandler:": [0: "v@?@", 1: "v@?"],
        "runAnimationGroup:": [0: "v@?@"],
        "addLocalMonitorForEventsMatchingMask:handler:": [1: "@@?@"],
        "addGlobalMonitorForEventsMatchingMask:handler:": [1: "v@?@"],
        "performBlock:": [0: "v@?"],
        "performBlockAndWait:": [0: "v@?"],
    ]

    static func signatures(_ sel: String, receiver: AnyObject, args: [STType]) -> [Int: String] {
        guard args.contains(where: { if case .block = $0 { return true }; return false }) else { return [:] }
        let cls: AnyClass? = object_isClass(receiver) ? asClass(receiver) : object_getClass(receiver)
        let meta = STAPIMetadata.shared.blockSignatures(forSelector: sel, receiverClass: cls)
        if !meta.isEmpty { return meta }
        for (cname, s, sigs) in classSpecific where s == sel {
            if let c = NSClassFromString(cname), let k = cls, isSubclass(k, of: c) { return sigs }
        }
        return general[sel] ?? [:]
    }

    private static func isSubclass(_ k: AnyClass, of c: AnyClass) -> Bool {
        var x: AnyClass? = k
        while let y = x { if y === c { return true }; x = class_getSuperclass(y) }
        return false
    }
}

/// One libffi closure per block signature; it dispatches to the STBlock stored in the block literal.
final class BlockTrampoline {
    let signature: String
    let ret: STType
    let args: [STType]
    let descriptor: UnsafeMutableRawPointer
    private(set) var code: UnsafeMutableRawPointer!
    private var cif = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
    private var closure: UnsafeMutableRawPointer?

    init(signature: String) throws {
        self.signature = signature
        let sig = try TypeEncoding.parseSignature(signature)
        guard sig.count >= 2, case .block = sig[1] else {
            throw TypeError(message: "block signature '\(signature)' must start with <return>@? (e.g. 'v@?@')")
        }
        ret = sig[0]
        args = Array(sig[2...])
        for t in [ret] + args {
            if let r = TypeEncoding.unsupportedReason(t) { throw TypeError(message: "block signature uses an unsupported type (\(r))") }
        }
        let n = args.count + 1
        let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: n)
        atypes[0] = st_ffi_type(CChar(UInt8(ascii: "^")))
        for (i, t) in args.enumerated() { atypes[i + 1] = try TypeEncoding.ffiType(t) }
        guard st_ffi_prep_cif(cif, UInt32(n), try TypeEncoding.ffiType(ret), atypes) == 0 else {
            throw TypeError(message: "ffi_prep_cif failed for block signature '\(signature)'")
        }
        descriptor = st_block_descriptor_create(signature)
        var c: UnsafeMutableRawPointer? = nil
        closure = st_closure_create(cif, blockClosureEntry, Unmanaged.passUnretained(self).toOpaque(), &c)
        guard closure != nil, let entry = c else { throw TypeError(message: "could not allocate an ffi closure") }
        code = entry
    }

    func handle(_ b: STBlock, _ retp: UnsafeMutableRawPointer, _ argp: UnsafeMutablePointer<UnsafeMutableRawPointer?>) {
        let retSize = max(TypeEncoding.layout(ret).size, 8)
        guard let I = b.interpreter else { retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize); return }
        let n = min(b.numArgs, args.count)
        if st_is_main_thread() && I.pendingUnwind != nil {
            // An earlier callback of the same foreign call failed: do not run the block (DESIGN 3.5).
            retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
            return
        }
        if b.numArgs > args.count {
            retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
            I.callbackFailed(I.makeError(STRuntimeError.self, "block \(b.node.sourceText.prefix(40)) takes \(b.numArgs) arguments but the callback (\(signature)) provides \(args.count)"))
            return
        }
        if !st_is_main_thread() {
            // Convert arguments now: they are only valid during this call. Selectors are interned on
            // the main thread; pointer arguments become nil for asynchronous delivery (they would dangle).
            var vals: [AnyObject?] = []
            var selNames: [Int: String] = [:]
            for i in 0..<n {
                switch args[i] {
                case .sel:
                    if let raw = argp[i + 1]!.load(as: UnsafeRawPointer?.self) {
                        selNames[i] = NSStringFromSelector(unsafeBitCast(raw, to: Selector.self))
                    }
                    vals.append(nil)
                case .pointer, .array:
                    vals.append(ret.isVoid ? nil : (try? Convert.load(args[i], from: argp[i + 1]!, interp: I)))
                default:
                    vals.append(try? Convert.load(args[i], from: argp[i + 1]!, interp: I))
                }
            }
            func fixSelectors(_ v: [AnyObject?]) -> [AnyObject?] {
                var v = v
                for (i, s) in selNames { v[i] = STSymbol.intern(s) }
                return v
            }
            if ret.isVoid {
                DispatchQueue.main.async { self.run(I, b, fixSelectors(vals), nil) }
                return
            }
            let sig = signature
            if st_foreign_depth() > 0 {
                // The main thread is blocked inside the foreign call that triggered this callback
                // (e.g. concurrent enumeration); dispatching synchronously to it would deadlock.
                // The call that triggered it raises an error once it returns (see STBridge.checkDroppedCallbacks).
                retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
                st_dropped_callback()
                return
            }
            DispatchQueue.main.sync {
                I.warningHandler("block callback (\(sig)) arrived off the main thread; ran it synchronously on the main thread")
                self.run(I, b, fixSelectors(vals), retp)
            }
            return
        }
        var vals: [AnyObject?] = []
        do {
            for i in 0..<n { vals.append(try Convert.load(args[i], from: argp[i + 1]!, interp: I)) }
        } catch {
            retp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
            I.callbackFailed(error)
            return
        }
        run(I, b, vals, retp)
    }

    private func run(_ I: STInterpreter, _ b: STBlock, _ vals: [AnyObject?], _ retp: UnsafeMutableRawPointer?) {
        let retSize = max(TypeEncoding.layout(ret).size, 8)
        var result: AnyObject? = nil
        var ok = I.pendingUnwind == nil
        if ok {
            let entry = I.callbackEnter()
            defer { I.callbackLeave(entry) }
            autoreleasepool {
                do { result = try I.callBlock(b, vals) } catch {
                    ok = false
                    I.callbackFailed(error)
                }
            }
        }
        guard let rp = retp else { return }
        rp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
        if !ok || ret.isVoid { return }
        let st = CallState(I, what: "result of block callback (\(signature))")
        defer { st.cleanup() }
        do { try Convert.storeClosureReturn(result, as: ret, to: rp, state: st) } catch {
            rp.initializeMemory(as: UInt8.self, repeating: 0, count: retSize)
            I.callbackFailed(error)
        }
    }
}

private let blockClosureEntry: st_closure_fn = { _, ret, args, user in
    let tr = Unmanaged<BlockTrampoline>.fromOpaque(user!).takeUnretainedValue()
    let blk = args[0]!.load(as: UnsafeMutableRawPointer.self)
    let b = Unmanaged<STBlock>.fromOpaque(st_block_get_context(blk)!).takeUnretainedValue()
    tr.handle(b, ret, args)
}

extension STBridge {
    func trampoline(_ signature: String) throws -> BlockTrampoline {
        if let t = trampolines[signature] { return t }
        do {
            let t = try BlockTrampoline(signature: signature)
            trampolines[signature] = t
            return t
        } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, e.message)
        }
    }

    /// Creates a heap ObjC block (+1) that calls the Smalltalk block.
    func makeObjCBlock(_ b: STBlock, signature: String) throws -> UnsafeMutableRawPointer {
        let tr = try trampoline(signature)
        if b.numArgs > tr.args.count {
            throw interp.makeError(STTypeMismatch.self, "block \(b.node.sourceText.prefix(40)) takes \(b.numArgs) arguments but the expected block type '\(signature)' provides \(tr.args.count)")
        }
        return st_block_create(tr.code, tr.descriptor, Unmanaged.passUnretained(b).toOpaque())
    }

    /// Calls an ObjC block object from Smalltalk using its embedded signature.
    func callObjCBlock(_ blk: AnyObject, _ args: [AnyObject?]) throws -> AnyObject? {
        let raw = Unmanaged.passUnretained(blk).toOpaque()
        guard let s = st_block_signature(raw) else {
            throw interp.makeError(STTypeMismatch.self, "this ObjC block has no type signature and cannot be called")
        }
        let sigText = String(cString: s)
        let sig: [STType]
        do { sig = try TypeEncoding.parseSignature(sigText) } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, "block signature '\(sigText)': \(e.message)")
        }
        let types = Array(sig.dropFirst(2))
        guard types.count == args.count else {
            throw interp.makeError(STRuntimeError.self, "ObjC block (\(sigText)) expects \(types.count) argument(s) but got \(args.count)")
        }
        let n = types.count + 1
        let atypes = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: n)
        let cif = UnsafeMutablePointer<ffi_cif>.allocate(capacity: 1)
        defer { atypes.deallocate(); cif.deallocate() }
        do {
            atypes[0] = st_ffi_type(CChar(UInt8(ascii: "^")))
            for (i, t) in types.enumerated() { atypes[i + 1] = try TypeEncoding.ffiType(t) }
            guard st_ffi_prep_cif(cif, UInt32(n), try TypeEncoding.ffiType(sig[0]), atypes) == 0 else {
                throw TypeError(message: "ffi_prep_cif failed")
            }
        } catch let e as TypeError {
            throw interp.makeError(STTypeMismatch.self, "block signature '\(sigText)': \(e.message)")
        }
        let invoke = raw.load(fromByteOffset: 16, as: UnsafeMutableRawPointer.self)
        let state = CallState(interp, what: "ObjC block")
        defer { state.cleanup() }
        return try ffiInvoke(cif: cif, fn: invoke, prefixCount: 1, prefix: { [raw] }, types: types, values: args,
                             ret: sig[0], state: state, selName: "ObjC block", errorIndex: nil, retained: false, boolForChar: false)
    }
}
