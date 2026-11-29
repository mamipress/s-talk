import Foundation
import STShim

/// Temporary resources of one foreign call; released by cleanup().
final class CallState {
    unowned let interp: STInterpreter
    var what: String
    var cStrings: [UnsafeMutablePointer<CChar>] = []
    var blocks: [UnsafeMutableRawPointer] = []
    var buffers: [UnsafeMutableRawPointer] = []
    var refs: [(STRef, STType, UnsafeMutableRawPointer)] = []
    var keepAlive: [AnyObject] = []
    /// Block signatures by argument index (from the metadata table).
    var blockSignatures: [Int: String] = [:]

    init(_ interp: STInterpreter, what: String) { self.interp = interp; self.what = what }

    func writeBackRefs() throws {
        for (ref, t, buf) in refs { ref.value = try Convert.load(t, from: buf, interp: interp) }
    }

    func cleanup() {
        for s in cStrings { free(s) }
        for b in blocks { st_release(b) }
        for b in buffers { b.deallocate() }
        cStrings = []; blocks = []; buffers = []
    }
}

enum Convert {
    // MARK: memory -> Smalltalk

    static func load(_ t: STType, from p: UnsafeRawPointer, interp: STInterpreter, boolForChar: Bool = false) throws -> AnyObject? {
        switch t {
        case .void: return nil
        case .bool: return stBool(p.load(as: UInt8.self) != 0)
        case .char:
            let v = p.load(as: Int8.self)
            return boolForChar ? stBool(v != 0) : makeInt(Int64(v))
        case .uchar: return makeInt(Int64(p.load(as: UInt8.self)))
        case .short: return makeInt(Int64(p.load(as: Int16.self)))
        case .ushort: return makeInt(Int64(p.load(as: UInt16.self)))
        case .int, .long: return makeInt(Int64(p.load(as: Int32.self)))
        case .uint, .ulong: return makeInt(Int64(p.load(as: UInt32.self)))
        case .longlong: return makeInt(p.load(as: Int64.self))
        case .ulonglong:
            let u = p.load(as: UInt64.self)
            return u > UInt64(Int64.max) ? makeDouble(Double(u)) : makeInt(Int64(u))
        case .float: return makeDouble(Double(p.load(as: Float.self)))
        case .double: return makeDouble(p.load(as: Double.self))
        case .object, .klass, .block:
            guard let o = p.load(as: UnsafeRawPointer?.self) else { return nil }
            return Unmanaged<AnyObject>.fromOpaque(o).takeUnretainedValue()
        case .sel:
            guard let raw = p.load(as: UnsafeRawPointer?.self) else { return nil }
            let sel = unsafeBitCast(raw, to: Selector.self)
            return STSymbol.intern(NSStringFromSelector(sel))
        case .cstring:
            guard let c = p.load(as: UnsafePointer<CChar>?.self) else { return nil }
            return NSString(utf8String: c)
        case .pointer(let pt):
            guard let a = p.load(as: UnsafeMutableRawPointer?.self) else { return nil }
            return STPointer(a, pointee: pt)
        case .structure(_, _, let enc):
            return NSValue(bytes: p, objCType: enc)
        case .array(_, let e):
            return STPointer(UnsafeMutableRawPointer(mutating: p), pointee: e)
        case .unsupported(let why):
            throw interp.makeError(STTypeMismatch.self, "cannot convert value of unsupported type (\(why))")
        }
    }

    // MARK: Smalltalk -> memory

    static func mismatch(_ v: AnyObject?, _ t: STType, _ st: CallState) -> STError {
        st.interp.makeError(STTypeMismatch.self, "\(st.what) expects \(t.displayName) but got \(st.interp.printString(v))")
    }

    private static func integer(_ v: AnyObject?, _ t: STType, _ st: CallState, min: Int64, max: Int64, allowBool: Bool) throws -> Int64 {
        if isBoolean(v) {
            if allowBool { return v === stTrue ? 1 : 0 }
            throw mismatch(v, t, st)
        }
        guard let i = intValue(v) else { throw mismatch(v, t, st) }
        guard i >= min && i <= max else {
            throw st.interp.makeError(STTypeMismatch.self, "\(st.what) expects \(t.displayName) but \(i) is out of range")
        }
        return i
    }

    static func store(_ v: AnyObject?, as t: STType, to p: UnsafeMutableRawPointer, state st: CallState, argIndex: Int = -1) throws {
        switch t {
        case .void:
            break
        case .bool:
            if isBoolean(v) { p.storeBytes(of: UInt8(v === stTrue ? 1 : 0), as: UInt8.self) }
            else if let i = intValue(v) { p.storeBytes(of: UInt8(i != 0 ? 1 : 0), as: UInt8.self) }
            else { throw mismatch(v, t, st) }
        case .char:
            p.storeBytes(of: Int8(try integer(v, t, st, min: -128, max: 127, allowBool: true)), as: Int8.self)
        case .uchar:
            p.storeBytes(of: UInt8(try integer(v, t, st, min: 0, max: 255, allowBool: true)), as: UInt8.self)
        case .short:
            p.storeBytes(of: Int16(try integer(v, t, st, min: Int64(Int16.min), max: Int64(Int16.max), allowBool: false)), as: Int16.self)
        case .ushort:
            p.storeBytes(of: UInt16(try integer(v, t, st, min: 0, max: Int64(UInt16.max), allowBool: false)), as: UInt16.self)
        case .int, .long:
            p.storeBytes(of: Int32(try integer(v, t, st, min: Int64(Int32.min), max: Int64(Int32.max), allowBool: false)), as: Int32.self)
        case .uint, .ulong:
            p.storeBytes(of: UInt32(try integer(v, t, st, min: 0, max: Int64(UInt32.max), allowBool: false)), as: UInt32.self)
        case .longlong:
            p.storeBytes(of: try integer(v, t, st, min: Int64.min, max: Int64.max, allowBool: false), as: Int64.self)
        case .ulonglong:
            if case .dbl(let d)? = numValue(v), d >= 9.2e18, d <= 1.8446744073709552e19, d.rounded() == d {
                p.storeBytes(of: d >= 18446744073709551615.0 ? UInt64.max : UInt64(d), as: UInt64.self)
            } else {
                p.storeBytes(of: UInt64(try integer(v, t, st, min: 0, max: Int64.max, allowBool: false)), as: UInt64.self)
            }
        case .float:
            guard let n = numValue(v) else { throw mismatch(v, t, st) }
            p.storeBytes(of: Float(n.double), as: Float.self)
        case .double:
            guard let n = numValue(v) else { throw mismatch(v, t, st) }
            p.storeBytes(of: n.double, as: Double.self)
        case .object:
            p.storeBytes(of: v.map { Unmanaged.passUnretained($0).toOpaque() }, as: UnsafeMutableRawPointer?.self)
        case .klass:
            if let o = v, !object_isClass(o) { throw mismatch(v, t, st) }
            p.storeBytes(of: v.map { Unmanaged.passUnretained($0).toOpaque() }, as: UnsafeMutableRawPointer?.self)
        case .sel:
            var name: String?
            if let s = v as? STSymbol { name = s.name } else if let s = v as? String { name = s } else if v != nil { throw mismatch(v, t, st) }
            let raw: UnsafeMutableRawPointer? = name.map { unsafeBitCast(NSSelectorFromString($0), to: UnsafeMutableRawPointer.self) }
            p.storeBytes(of: raw, as: UnsafeMutableRawPointer?.self)
        case .cstring:
            p.storeBytes(of: try cString(v, t, st), as: UnsafeMutableRawPointer?.self)
        case .block:
            guard let o = v else { p.storeBytes(of: nil as UnsafeMutableRawPointer?, as: UnsafeMutableRawPointer?.self); return }
            if let b = o as? STBlock {
                let sig: String
                if let s = b.signature ?? st.blockSignatures[argIndex] {
                    sig = s
                } else if b.numArgs == 0 {
                    sig = STBridge.defaultBlockSignature(0)
                } else {
                    // Guessing the argument types (e.g. treating a BOOL * as an object) can crash the process.
                    throw st.interp.makeError(STTypeMismatch.self, "\(st.what): the block type of this parameter is not known, so the block's \(b.numArgs) argument(s) cannot be converted safely; give the signature with asBlock: (e.g. [:x | ...] asBlock: 'v@?@')")
                }
                let blk = try st.interp.bridge.makeObjCBlock(b, signature: sig)
                st.blocks.append(blk)
                p.storeBytes(of: blk, as: UnsafeMutableRawPointer?.self)
            } else if st_is_block(Unmanaged.passUnretained(o).toOpaque()) {
                p.storeBytes(of: Unmanaged.passUnretained(o).toOpaque(), as: UnsafeMutableRawPointer?.self)
            } else {
                throw mismatch(v, t, st)
            }
        case .pointer(let pt):
            p.storeBytes(of: try pointer(v, pt, t, st), as: UnsafeMutableRawPointer?.self)
        case .array(_, let e):
            p.storeBytes(of: try pointer(v, e, t, st), as: UnsafeMutableRawPointer?.self)
        case .structure(_, let fields, let enc):
            if fields.isEmpty { throw st.interp.makeError(STTypeMismatch.self, "\(st.what): opaque struct cannot be passed by value") }
            let size = TypeEncoding.layout(t).size
            if let val = v as? NSValue, !(val is NSNumber) {
                let venc = String(cString: val.objCType)
                let compatible = venc == enc || ((try? TypeEncoding.parseType(venc)).map {
                    TypeEncoding.flatCodes($0) == TypeEncoding.flatCodes(t) && TypeEncoding.layout($0).size == size } ?? false)
                guard compatible else { throw mismatch(v, t, st) }
                let (buf, vsize) = nsValueBytes(val)
                defer { buf.deallocate() }
                guard vsize == size else { throw mismatch(v, t, st) }
                p.copyMemory(from: buf, byteCount: size)
                return
            }
            if let arr = v as? NSArray {
                let leaves = TypeEncoding.flatten(t), offs = TypeEncoding.flatOffsets(t)
                guard arrayCount(arr) == leaves.count else { throw mismatch(v, t, st) }
                for (k, leaf) in leaves.enumerated() { try store(arrayAt(arr, k), as: leaf, to: p + offs[k], state: st) }
                return
            }
            throw mismatch(v, t, st)
        case .unsupported(let why):
            throw st.interp.makeError(STTypeMismatch.self, "\(st.what) has an unsupported type (\(why))")
        }
    }

    private static func cString(_ v: AnyObject?, _ t: STType, _ st: CallState) throws -> UnsafeMutableRawPointer? {
        guard let o = v else { return nil }
        if let s = o as? String {
            let c = strdup(s)!
            st.cStrings.append(c)
            return UnsafeMutableRawPointer(c)
        }
        if let s = o as? STSymbol {
            let c = strdup(s.name)!
            st.cStrings.append(c)
            return UnsafeMutableRawPointer(c)
        }
        if let p = o as? STPointer { return p.address }
        throw mismatch(v, t, st)
    }

    private static func pointer(_ v: AnyObject?, _ pt: STType, _ t: STType, _ st: CallState) throws -> UnsafeMutableRawPointer? {
        guard let o = v else { return nil }
        if let p = o as? STPointer { return p.address }
        // CoreFoundation references are objects (toll-free bridging): strings, numbers, CF constants ...
        if STAPIMetadata.isCFObjectPointer(t), !(o is STRef) { return Unmanaged.passUnretained(o).toOpaque() }
        if let ref = o as? STRef {
            if TypeEncoding.unsupportedReason(pt) != nil || pt.isVoid {
                throw st.interp.makeError(STTypeMismatch.self, "\(st.what): cannot use a Ref for \(t.displayName)")
            }
            let l = TypeEncoding.layout(pt)
            let buf = UnsafeMutableRawPointer.allocate(byteCount: max(l.size, 8), alignment: max(l.align, 8))
            buf.initializeMemory(as: UInt8.self, repeating: 0, count: max(l.size, 8))
            st.buffers.append(buf)
            if let initial = ref.value { try store(initial, as: pt, to: buf, state: st) }
            st.refs.append((ref, pt, buf))
            return buf
        }
        if let d = o as? NSMutableData { st.keepAlive.append(d); return d.mutableBytes }
        if let d = o as? NSData { st.keepAlive.append(d); return UnsafeMutableRawPointer(mutating: d.bytes) }
        switch pt {
        case .char, .uchar:
            if o is String || o is STSymbol { return try cString(v, t, st) }
        default: break
        }
        throw mismatch(v, t, st)
    }

    /// Writes a callback return value. Integral results narrower than ffi_arg are widened, as libffi requires.
    static func storeClosureReturn(_ v: AnyObject?, as t: STType, to p: UnsafeMutableRawPointer, state st: CallState) throws {
        switch t {
        case .bool, .char, .short, .int, .long:
            let tmp = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
            defer { tmp.deallocate() }
            tmp.storeBytes(of: UInt64(0), as: UInt64.self)
            try store(v, as: t, to: tmp, state: st)
            let wide: Int64
            switch t {
            case .bool: wide = Int64(tmp.load(as: UInt8.self))
            case .char: wide = Int64(tmp.load(as: Int8.self))
            case .short: wide = Int64(tmp.load(as: Int16.self))
            default: wide = Int64(tmp.load(as: Int32.self))
            }
            p.storeBytes(of: wide, as: Int64.self)
        case .uchar, .ushort, .uint, .ulong:
            let tmp = UnsafeMutableRawPointer.allocate(byteCount: 8, alignment: 8)
            defer { tmp.deallocate() }
            tmp.storeBytes(of: UInt64(0), as: UInt64.self)
            try store(v, as: t, to: tmp, state: st)
            p.storeBytes(of: tmp.load(as: UInt64.self), as: UInt64.self)
        case .object, .klass:
            // Callback results are returned +0; keep them alive until the enclosing pool drains.
            if let o = v { _ = Unmanaged.passRetained(o).autorelease() }
            try store(v, as: t, to: p, state: st)
        default:
            try store(v, as: t, to: p, state: st)
        }
    }
}
