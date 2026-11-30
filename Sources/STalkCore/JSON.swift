import Foundation

/// A JSON value with a deterministic writer (sorted keys, two-space indentation, scalar arrays on one line)
/// and a parser that reports line and column. `.stui`, `stalk.json` and `stalk.lock` are read and written only through this type,
/// so saving an unchanged document reproduces the bytes the builder wrote.
public enum JSONValue: Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    // MARK: accessors

    public var string: String? { if case .string(let s) = self { return s }; return nil }
    public var number: Double? { if case .number(let n) = self { return n }; return nil }
    public var bool: Bool? { if case .bool(let b) = self { return b }; return nil }
    public var array: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var object: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }
    public var isNull: Bool { if case .null = self { return true }; return false }
    public subscript(key: String) -> JSONValue? { object?[key] }

    /// An array of numbers (e.g. a frame), or nil.
    public var numbers: [Double]? {
        guard let a = array else { return nil }
        let n = a.compactMap { $0.number }
        return n.count == a.count ? n : nil
    }
    /// An array of strings, or nil.
    public var strings: [String]? {
        guard let a = array else { return nil }
        let s = a.compactMap { $0.string }
        return s.count == a.count ? s : nil
    }

    public static func numbers(_ n: [Double]) -> JSONValue { .array(n.map { .number($0) }) }
    public static func strings(_ s: [String]) -> JSONValue { .array(s.map { .string($0) }) }

    /// Short human-readable form for messages.
    public var brief: String {
        let s = JSONWriter.write(self, pretty: false)
        return s.count > 60 ? String(s.prefix(57)) + "..." : s
    }

    // MARK: Foundation bridging (KVC, Smalltalk)

    /// Foundation object (NSString, NSNumber, NSArray, NSDictionary, NSNull).
    public var foundationObject: AnyObject {
        switch self {
        case .null: return NSNull()
        case .bool(let b): return NSNumber(value: b)
        case .number(let n): return n == n.rounded() && abs(n) < 1e15 ? NSNumber(value: Int64(n)) : NSNumber(value: n)
        case .string(let s): return s as NSString
        case .array(let a): return a.map { $0.foundationObject } as NSArray
        case .object(let o): return o.mapValues { $0.foundationObject } as NSDictionary
        }
    }

    public init(foundation o: Any?) {
        switch o {
        case nil, is NSNull: self = .null
        case let n as NSNumber:
            if CFGetTypeID(n) == CFBooleanGetTypeID() { self = .bool(n.boolValue) } else { self = .number(n.doubleValue) }
        case let s as String: self = .string(s)
        case let a as [Any]: self = .array(a.map { JSONValue(foundation: $0) })
        case let d as [String: Any]: self = .object(d.mapValues { JSONValue(foundation: $0) })
        default: self = .string("\(o!)")
        }
    }
}

/// A JSON syntax error with its position (1-based line and column).
public struct JSONParseError: Error, CustomStringConvertible {
    public let message: String
    public let line: Int
    public let column: Int
    public var description: String { "line \(line), column \(column): \(message)" }
}

public enum JSONWriter {
    /// Pretty: two-space indentation, `"key": value`, keys sorted, arrays of scalars on one line, trailing newline.
    public static func write(_ v: JSONValue, pretty: Bool = true) -> String {
        var out = ""
        emit(v, indent: 0, pretty: pretty, into: &out)
        if pretty { out += "\n" }
        return out
    }

    static func emit(_ v: JSONValue, indent: Int, pretty: Bool, into out: inout String) {
        switch v {
        case .null: out += "null"
        case .bool(let b): out += b ? "true" : "false"
        case .number(let n): out += number(n)
        case .string(let s): quote(s, into: &out)
        case .array(let a):
            if a.isEmpty { out += "[]"; return }
            let scalar = a.allSatisfy { if case .array = $0 { return false }; if case .object = $0 { return false }; return true }
            if scalar || !pretty {
                out += "["
                for (i, e) in a.enumerated() { if i > 0 { out += ", " }; emit(e, indent: indent, pretty: false, into: &out) }
                out += "]"
                return
            }
            let pad = String(repeating: "  ", count: indent + 1)
            out += "[\n"
            for (i, e) in a.enumerated() {
                out += pad
                emit(e, indent: indent + 1, pretty: true, into: &out)
                out += i == a.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: "  ", count: indent) + "]"
        case .object(let o):
            if o.isEmpty { out += "{}"; return }
            let keys = o.keys.sorted()
            if !pretty {
                out += "{"
                for (i, k) in keys.enumerated() { if i > 0 { out += ", " }; quote(k, into: &out); out += ": "; emit(o[k]!, indent: 0, pretty: false, into: &out) }
                out += "}"
                return
            }
            let pad = String(repeating: "  ", count: indent + 1)
            out += "{\n"
            for (i, k) in keys.enumerated() {
                out += pad
                quote(k, into: &out)
                out += ": "
                emit(o[k]!, indent: indent + 1, pretty: true, into: &out)
                out += i == keys.count - 1 ? "\n" : ",\n"
            }
            out += String(repeating: "  ", count: indent) + "}"
        }
    }

    /// Integers without a fraction; other numbers in the shortest form that reads back identically.
    public static func number(_ n: Double) -> String {
        if !n.isFinite { return "0" }
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        return "\(n)"
    }

    static func quote(_ s: String, into out: inout String) {
        out += "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if u.value < 0x20 { out += String(format: "\\u%04x", u.value) } else { out.unicodeScalars.append(u) }
            }
        }
        out += "\""
    }
}

/// Strict JSON parser (RFC 8259) with line/column errors.
public struct JSONParser {
    private let s: [UInt8]
    private var i = 0

    public static func parse(_ text: String) throws -> JSONValue {
        var p = JSONParser(s: Array(text.utf8))
        p.skipWS()
        let v = try p.value(depth: 0)
        p.skipWS()
        if p.i < p.s.count { throw p.error("unexpected text after the end of the document") }
        return v
    }

    private init(s: [UInt8]) { self.s = s }

    private func error(_ msg: String) -> JSONParseError {
        var line = 1, col = 1
        var k = 0
        // Columns count characters, not bytes.
        while k < min(i, s.count) {
            if s[k] == 10 { line += 1; col = 1 } else if s[k] & 0xC0 != 0x80 { col += 1 }
            k += 1
        }
        return JSONParseError(message: msg, line: line, column: col)
    }

    private mutating func skipWS() {
        while i < s.count, s[i] == 32 || s[i] == 9 || s[i] == 10 || s[i] == 13 { i += 1 }
    }

    private mutating func value(depth: Int) throws -> JSONValue {
        guard depth < 200 else { throw error("nesting too deep") }
        guard i < s.count else { throw error("unexpected end of document") }
        switch s[i] {
        case UInt8(ascii: "{"):
            i += 1
            var o: [String: JSONValue] = [:]
            skipWS()
            if i < s.count, s[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
            while true {
                skipWS()
                guard i < s.count, s[i] == UInt8(ascii: "\"") else { throw error("expected a string key") }
                let k = try string()
                skipWS()
                guard i < s.count, s[i] == UInt8(ascii: ":") else { throw error("expected ':' after key \"\(k)\"") }
                i += 1
                skipWS()
                if o[k] != nil { throw error("duplicate key \"\(k)\"") }
                o[k] = try value(depth: depth + 1)
                skipWS()
                guard i < s.count else { throw error("unterminated object") }
                if s[i] == UInt8(ascii: ",") { i += 1; continue }
                if s[i] == UInt8(ascii: "}") { i += 1; return .object(o) }
                throw error("expected ',' or '}' in object")
            }
        case UInt8(ascii: "["):
            i += 1
            var a: [JSONValue] = []
            skipWS()
            if i < s.count, s[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
            while true {
                skipWS()
                a.append(try value(depth: depth + 1))
                skipWS()
                guard i < s.count else { throw error("unterminated array") }
                if s[i] == UInt8(ascii: ",") { i += 1; continue }
                if s[i] == UInt8(ascii: "]") { i += 1; return .array(a) }
                throw error("expected ',' or ']' in array")
            }
        case UInt8(ascii: "\""):
            return .string(try string())
        case UInt8(ascii: "t"): try literal("true"); return .bool(true)
        case UInt8(ascii: "f"): try literal("false"); return .bool(false)
        case UInt8(ascii: "n"): try literal("null"); return .null
        case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"):
            return .number(try number())
        default:
            throw error("unexpected character '\(String(UnicodeScalar(s[i])))'")
        }
    }

    private mutating func literal(_ word: String) throws {
        let w = Array(word.utf8)
        guard i + w.count <= s.count, Array(s[i..<i + w.count]) == w else { throw error("invalid literal (expected \(word))") }
        i += w.count
    }

    private mutating func number() throws -> Double {
        let start = i
        if s[i] == UInt8(ascii: "-") { i += 1 }
        func digits() -> Int { let b = i; while i < s.count, s[i] >= 48, s[i] <= 57 { i += 1 }; return i - b }
        guard digits() > 0 else { throw error("invalid number") }
        if i < s.count, s[i] == UInt8(ascii: ".") { i += 1; guard digits() > 0 else { throw error("invalid number") } }
        if i < s.count, s[i] == UInt8(ascii: "e") || s[i] == UInt8(ascii: "E") {
            i += 1
            if i < s.count, s[i] == UInt8(ascii: "+") || s[i] == UInt8(ascii: "-") { i += 1 }
            guard digits() > 0 else { throw error("invalid number") }
        }
        guard let d = Double(String(decoding: s[start..<i], as: UTF8.self)) else { throw error("invalid number") }
        return d
    }

    private mutating func string() throws -> String {
        i += 1
        var bytes: [UInt8] = []
        while true {
            guard i < s.count else { throw error("unterminated string") }
            let c = s[i]
            if c == UInt8(ascii: "\"") { i += 1; break }
            if c < 0x20 { throw error("control character in string") }
            if c != UInt8(ascii: "\\") { bytes.append(c); i += 1; continue }
            i += 1
            guard i < s.count else { throw error("unterminated string") }
            let e = s[i]
            i += 1
            switch e {
            case UInt8(ascii: "\""): bytes.append(34)
            case UInt8(ascii: "\\"): bytes.append(92)
            case UInt8(ascii: "/"): bytes.append(47)
            case UInt8(ascii: "b"): bytes.append(8)
            case UInt8(ascii: "f"): bytes.append(12)
            case UInt8(ascii: "n"): bytes.append(10)
            case UInt8(ascii: "r"): bytes.append(13)
            case UInt8(ascii: "t"): bytes.append(9)
            case UInt8(ascii: "u"):
                var code = try hex4()
                if (0xD800...0xDBFF).contains(code) {
                    guard i + 1 < s.count, s[i] == 92, s[i + 1] == UInt8(ascii: "u") else { throw error("unpaired surrogate") }
                    i += 2
                    let lo = try hex4()
                    guard (0xDC00...0xDFFF).contains(lo) else { throw error("unpaired surrogate") }
                    code = 0x10000 + ((code - 0xD800) << 10) + (lo - 0xDC00)
                }
                guard let u = UnicodeScalar(code) else { throw error("invalid \\u escape") }
                bytes.append(contentsOf: Array(String(Character(u)).utf8))
            default: throw error("invalid escape '\\\(String(UnicodeScalar(e)))'")
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private mutating func hex4() throws -> UInt32 {
        guard i + 4 <= s.count, let v = UInt32(String(decoding: s[i..<i + 4], as: UTF8.self), radix: 16) else { throw error("invalid \\u escape") }
        i += 4
        return v
    }
}
