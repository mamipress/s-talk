import Foundation
import STShim

/// Parsed ObjC type encoding.
indirect enum STType {
    case void, bool, char, uchar, short, ushort, int, uint, long, ulong, longlong, ulonglong, float, double
    case object, block, klass, sel, cstring
    case pointer(STType)
    case structure(name: String, fields: [STType], encoding: String)
    case array(Int, STType)
    case unsupported(String)

    var isObject: Bool { if case .object = self { return true }; if case .klass = self { return true }; return false }
    var isVoid: Bool { if case .void = self { return true }; return false }
    var isIntegral: Bool {
        switch self {
        case .bool, .char, .uchar, .short, .ushort, .int, .uint, .long, .ulong, .longlong, .ulonglong: return true
        default: return false
        }
    }

    /// Human-readable name for error messages.
    var displayName: String {
        switch self {
        case .void: return "void (v)"
        case .bool: return "BOOL (B)"
        case .char: return "char (c)"
        case .uchar: return "unsigned char (C)"
        case .short: return "short (s)"
        case .ushort: return "unsigned short (S)"
        case .int: return "int (i)"
        case .uint: return "unsigned int (I)"
        case .long: return "long (l)"
        case .ulong: return "unsigned long (L)"
        case .longlong: return "NSInteger/long long (q)"
        case .ulonglong: return "NSUInteger/unsigned long long (Q)"
        case .float: return "float (f)"
        case .double: return "double (d)"
        case .object: return "object (@)"
        case .block: return "block (@?)"
        case .klass: return "Class (#)"
        case .sel: return "SEL (:)"
        case .cstring: return "C string (*)"
        case .pointer(let t): return "pointer to \(t.displayName)"
        case .structure(let n, _, _): return "struct \(n)"
        case .array(let n, let t): return "array [\(n) x \(t.displayName)]"
        case .unsupported(let why): return "unsupported type (\(why))"
        }
    }
}

struct TypeError: Error { let message: String }

enum TypeEncoding {
    /// Parses a method (or block / C function) signature: return type first, then arguments.
    /// Offsets and qualifiers are skipped.
    static func parseSignature(_ s: String) throws -> [STType] {
        var p = EncodingParser(Array(s.utf8))
        var out: [STType] = []
        while !p.atEnd {
            out.append(try p.parse())
            p.skipOffset()
        }
        if out.isEmpty { throw TypeError(message: "empty type encoding") }
        return out
    }

    /// Parses exactly one type.
    static func parseType(_ s: String) throws -> STType {
        var p = EncodingParser(Array(s.utf8))
        let t = try p.parse()
        p.skipOffset()
        if !p.atEnd { throw TypeError(message: "trailing characters in type encoding '\(s)'") }
        return t
    }

    /// Size and alignment following the C ABI on LP64.
    static func layout(_ t: STType) -> (size: Int, align: Int) {
        switch t {
        case .void: return (0, 1)
        case .bool, .char, .uchar: return (1, 1)
        case .short, .ushort: return (2, 2)
        case .int, .uint, .long, .ulong, .float: return (4, 4)
        case .longlong, .ulonglong, .double: return (8, 8)
        case .object, .block, .klass, .sel, .cstring, .pointer: return (8, 8)
        case .array(let n, let e):
            let l = layout(e)
            return (l.size * n, l.align)
        case .structure(_, let fields, _):
            var size = 0, align = 1
            for f in fields {
                let l = layout(f)
                size = (size + l.align - 1) / l.align * l.align
                size += l.size
                align = max(align, l.align)
            }
            size = (size + align - 1) / align * align
            return (size, align)
        case .unsupported: return (0, 1)
        }
    }

    /// Leaf (scalar) types of a struct, arrays expanded.
    static func flatten(_ t: STType) -> [STType] {
        switch t {
        case .structure(_, let fields, _): return fields.flatMap { flatten($0) }
        case .array(let n, let e): return Array(repeating: flatten(e), count: n).flatMap { $0 }
        default: return [t]
        }
    }

    static func flatOffsets(_ t: STType) -> [Int] {
        var out: [Int] = []
        func walk(_ t: STType, _ base: Int) {
            switch t {
            case .structure(_, let fields, _):
                var off = 0
                for f in fields {
                    let l = layout(f)
                    off = (off + l.align - 1) / l.align * l.align
                    walk(f, base + off)
                    off += l.size
                }
            case .array(let n, let e):
                let sz = layout(e).size
                for i in 0..<n { walk(e, base + i * sz) }
            default:
                out.append(base)
            }
        }
        walk(t, 0)
        return out
    }

    /// Single-letter code of a scalar leaf, for layout comparisons.
    static func code(_ t: STType) -> Character {
        switch t {
        case .bool: return "B"; case .char: return "c"; case .uchar: return "C"
        case .short: return "s"; case .ushort: return "S"; case .int: return "i"; case .uint: return "I"
        case .long: return "l"; case .ulong: return "L"; case .longlong: return "q"; case .ulonglong: return "Q"
        case .float: return "f"; case .double: return "d"
        case .object, .block: return "@"; case .klass: return "#"; case .sel: return ":"; case .cstring: return "*"
        case .pointer: return "^"
        default: return "?"
        }
    }

    static func flatCodes(_ t: STType) -> String { String(flatten(t).map(code)) }

    /// Reason why a type cannot be passed through libffi, or nil.
    static func unsupportedReason(_ t: STType) -> String? {
        switch t {
        case .unsupported(let why): return why
        case .structure(let n, let fields, _):
            if fields.isEmpty { return "opaque struct \(n) passed by value" }
            for f in fields { if let r = unsupportedReason(f) { return r } }
            return nil
        case .array(_, let e): return unsupportedReason(e)
        default: return nil
        }
    }

    private static var ffiCache: [String: UnsafeMutablePointer<ffi_type>] = [:]

    /// libffi type. Arrays (as arguments) decay to pointers.
    static func ffiType(_ t: STType) throws -> UnsafeMutablePointer<ffi_type> {
        func prim(_ c: Character) -> UnsafeMutablePointer<ffi_type> { st_ffi_type(CChar(c.asciiValue!))! }
        switch t {
        case .void: return prim("v")
        case .bool: return prim("B")
        case .char: return prim("c")
        case .uchar: return prim("C")
        case .short: return prim("s")
        case .ushort: return prim("S")
        case .int, .long: return prim("i")
        case .uint, .ulong: return prim("I")
        case .longlong: return prim("q")
        case .ulonglong: return prim("Q")
        case .float: return prim("f")
        case .double: return prim("d")
        case .object, .block, .klass, .sel, .cstring, .pointer, .array: return prim("^")
        case .structure(let name, let fields, let enc):
            if let c = ffiCache[enc] { return c }
            if fields.isEmpty { throw TypeError(message: "opaque struct \(name) cannot be passed by value") }
            var elems: [UnsafeMutablePointer<ffi_type>] = []
            for f in fields {
                if case .array(let n, let e) = f {
                    let et = try ffiType(e)
                    for _ in 0..<n { elems.append(et) }
                } else {
                    elems.append(try ffiType(f))
                }
            }
            let list = UnsafeMutablePointer<UnsafeMutablePointer<ffi_type>?>.allocate(capacity: elems.count + 1)
            for (i, e) in elems.enumerated() { list[i] = e }
            list[elems.count] = nil
            let ft = UnsafeMutablePointer<ffi_type>.allocate(capacity: 1)
            ft.initialize(to: ffi_type(size: 0, alignment: 0, type: UInt16(FFI_TYPE_STRUCT), elements: list))
            ffiCache[enc] = ft
            return ft
        case .unsupported(let why):
            throw TypeError(message: why)
        }
    }
}

/// Recursive-descent parser over an encoding string.
struct EncodingParser {
    let s: [UInt8]
    var i = 0
    init(_ s: [UInt8]) { self.s = s }

    var atEnd: Bool { i >= s.count }
    private func peek(_ k: Int = 0) -> UInt8? { i + k < s.count ? s[i + k] : nil }
    private func ch(_ c: Character) -> UInt8 { c.asciiValue! }

    mutating func skipOffset() {
        if peek() == ch("-") { i += 1 }
        while let c = peek(), c >= 48 && c <= 57 { i += 1 }
    }

    private mutating func skipQuoted() {
        if peek() == ch("\"") {
            i += 1
            while let c = peek(), c != ch("\"") { i += 1 }
            i += 1
        }
    }

    private func text(_ a: Int, _ b: Int) -> String { String(decoding: s[a..<b], as: UTF8.self) }

    mutating func parse() throws -> STType {
        // qualifiers: const, in, inout, out, bycopy, byref, oneway, atomic
        while let c = peek(), "rnNoORVA".utf8.contains(c) { i += 1 }
        guard let c = peek() else { throw TypeError(message: "unexpected end of type encoding") }
        i += 1
        switch Character(UnicodeScalar(c)) {
        case "c": return .char
        case "C": return .uchar
        case "s": return .short
        case "S": return .ushort
        case "i": return .int
        case "I": return .uint
        case "l": return .long
        case "L": return .ulong
        case "q": return .longlong
        case "Q": return .ulonglong
        case "f": return .float
        case "d": return .double
        case "B": return .bool
        case "v": return .void
        case "*": return .cstring
        case "#": return .klass
        case ":": return .sel
        case "D": return .unsupported("long double")
        case "j":
            _ = try parse()
            return .unsupported("complex number")
        case "?": return .unsupported("unknown type / function pointer")
        case "@":
            if peek() == ch("?") {
                i += 1
                if peek() == ch("<") {
                    var depth = 0
                    repeat {
                        if peek() == ch("<") { depth += 1 } else if peek() == ch(">") { depth -= 1 }
                        i += 1
                    } while depth > 0 && !atEnd
                }
                return .block
            }
            if peek() == ch("\"") { skipQuoted() }
            return .object
        case "^":
            if peek() == ch("?") { i += 1; return .pointer(.unsupported("function pointer")) }
            let t = try parse()
            return .pointer(t)
        case "b":
            skipOffset()
            return .unsupported("bitfield")
        case "[":
            let n0 = i
            while let d = peek(), d >= 48 && d <= 57 { i += 1 }
            let n = Int(text(n0, i)) ?? 0
            let e = try parse()
            guard peek() == ch("]") else { throw TypeError(message: "expected ']' in array encoding") }
            i += 1
            return .array(n, e)
        case "{":
            let start = i - 1
            let n0 = i
            while let d = peek(), d != ch("="), d != ch("}") { i += 1 }
            let name = text(n0, i)
            var fields: [STType] = []
            if peek() == ch("=") {
                i += 1
                while let d = peek(), d != ch("}") {
                    skipQuoted()
                    if peek() == ch("}") { break }
                    _ = d
                    fields.append(try parse())
                }
            }
            guard peek() == ch("}") else { throw TypeError(message: "expected '}' in struct encoding") }
            i += 1
            return .structure(name: name, fields: fields, encoding: text(start, i))
        case "(":
            var depth = 1
            while depth > 0, let d = peek() {
                if d == ch("(") { depth += 1 } else if d == ch(")") { depth -= 1 }
                i += 1
            }
            return .unsupported("union")
        default:
            throw TypeError(message: "unknown type code '\(Character(UnicodeScalar(c)))'")
        }
    }
}
