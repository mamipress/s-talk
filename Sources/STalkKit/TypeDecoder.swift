import Foundation
import STalkCore

/// Turns ObjC type encodings into readable declarations ("- (NSRect)frame", "@property (copy) NSString *title").
enum TypeDecoder {
    private static let structNames: [String: String] = [
        "CGRect": "NSRect", "CGPoint": "NSPoint", "CGSize": "NSSize", "_NSRange": "NSRange",
        "NSEdgeInsets": "NSEdgeInsets", "CGAffineTransform": "CGAffineTransform",
    ]

    /// Splits a method/ivar encoding into type strings, dropping frame offsets ("@24@0:8" -> ["@", "@", ":"]).
    static func split(_ enc: String) -> [String] {
        let c = Array(enc.unicodeScalars)
        var i = 0
        var out: [String] = []
        func skipDigits() { while i < c.count, c[i].properties.numericType != nil { i += 1 } }
        func one() -> String {
            let start = i
            while i < c.count, "rnNoORVA".unicodeScalars.contains(c[i]) { i += 1 }
            guard i < c.count else { return "" }
            let ch = c[i]
            i += 1
            switch ch {
            case "^": _ = one()
            case "@":
                if i < c.count, c[i] == "?" { i += 1; if i < c.count, c[i] == "<" { skipBalanced("<", ">") } }
                else if i < c.count, c[i] == "\"" { i += 1; while i < c.count, c[i] != "\"" { i += 1 }; i += 1 }
            case "{": i -= 1; skipBalanced("{", "}")
            case "(": i -= 1; skipBalanced("(", ")")
            case "[": i -= 1; skipBalanced("[", "]")
            case "b": skipDigits()
            default: break
            }
            var s = String.UnicodeScalarView()
            s.append(contentsOf: c[start..<min(i, c.count)])
            return String(s)
        }
        func skipBalanced(_ open: Unicode.Scalar, _ close: Unicode.Scalar) {
            var depth = 0
            while i < c.count {
                if c[i] == "\"" { i += 1; while i < c.count, c[i] != "\"" { i += 1 } }
                else if c[i] == open { depth += 1 }
                else if c[i] == close { depth -= 1; if depth == 0 { i += 1; return } }
                i += 1
            }
        }
        while i < c.count {
            let t = one()
            if t.isEmpty { break }
            out.append(t)
            skipDigits()
        }
        return out
    }

    /// Readable C-ish name of one type encoding.
    static func name(_ t: String) -> String {
        var s = Substring(t)
        var quals: [String] = []
        while let f = s.first, "rnNoORVA".contains(f) {
            switch f { case "r": quals.append("const"); case "o": quals.append("out"); case "n": quals.append("in"); case "N": quals.append("inout"); case "V": quals.append("oneway"); default: break }
            s = s.dropFirst()
        }
        let prefix = quals.isEmpty ? "" : quals.joined(separator: " ") + " "
        guard let f = s.first else { return prefix + "?" }
        let rest = String(s.dropFirst())
        let base: String
        switch f {
        case "v": base = "void"
        case "c": base = "char"
        case "C": base = "unsigned char"
        case "s": base = "short"
        case "S": base = "unsigned short"
        case "i": base = "int"
        case "I": base = "unsigned int"
        case "l": base = "long"
        case "L": base = "unsigned long"
        case "q": base = "NSInteger"
        case "Q": base = "NSUInteger"
        case "f": base = "float"
        case "d": base = "double"
        case "B": base = "BOOL"
        case "*": base = "char *"
        case "#": base = "Class"
        case ":": base = "SEL"
        case "?": base = "void *"
        case "@":
            if rest.hasPrefix("?") { base = "id /* block */" }
            else if rest.hasPrefix("\"") {
                let inner = rest.dropFirst().prefix { $0 != "\"" }
                if inner.hasPrefix("<") { base = "id" + inner } else { base = inner.isEmpty ? "id" : inner + " *" }
            } else { base = "id" }
        case "^": base = (rest == "v" ? "void" : name(rest)) + " *"
        case "{", "(":
            let nm = rest.prefix { $0 != "=" && $0 != "}" && $0 != ")" }
            let n = String(nm)
            base = structNames[n] ?? (n.isEmpty || n == "?" ? (f == "{" ? "struct" : "union") : n)
        case "[":
            let digits = rest.prefix { $0.isNumber }
            base = name(String(rest.dropFirst(digits.count).dropLast())) + "[\(digits)]"
        case "b": base = "unsigned int : \(rest)"
        default: base = String(s)
        }
        return prefix + base
    }

    /// "- (NSRect)frame", "- (void)setFrame:(NSRect) display:(BOOL)", "+ (id)stringWithFormat:(id)...".
    static func methodSignature(selector: String, types: String, classMethod: Bool) -> String {
        let parts = split(types)
        let ret = parts.first.map(name) ?? "id"
        let args = parts.count > 3 ? Array(parts[3...]) : []
        var s = (classMethod ? "+ " : "- ") + "(" + ret + ")"
        let pieces = selector.split(separator: ":", omittingEmptySubsequences: false).dropLast()
        if !selector.contains(":") { return s + selector }
        var segs: [String] = []
        for (k, p) in pieces.enumerated() {
            let ty = k < args.count ? name(args[k]) : "id"
            segs.append("\(p):(\(ty))")
        }
        s += segs.joined(separator: " ")
        if STIntrospection.isVariadicSelector(selector) { s += "..." }
        return s
    }

    /// "@property (nonatomic, copy, readonly) NSString *title;" from property attributes.
    static func propertyDeclaration(name n: String, attributes: String, classProperty: Bool = false) -> String {
        var type = "id"
        var attrs: [String] = classProperty ? ["class"] : []
        var readonly = false
        for a in splitAttributes(attributes) {
            guard let k = a.first else { continue }
            let v = String(a.dropFirst())
            switch k {
            case "T": type = name(v)
            case "R": readonly = true
            case "C": attrs.append("copy")
            case "&": attrs.append("strong")
            case "W": attrs.append("weak")
            case "N": attrs.insert("nonatomic", at: 0)
            case "G": attrs.append("getter=" + v)
            case "S": attrs.append("setter=" + v)
            case "D": attrs.append("dynamic")
            default: break
            }
        }
        if readonly { attrs.append("readonly") }
        let t = type.hasSuffix("*") ? type : type + " "
        return "@property " + (attrs.isEmpty ? "" : "(" + attrs.joined(separator: ", ") + ") ") + t + n + ";"
    }

    /// Attribute list split on commas outside quotes.
    static func splitAttributes(_ s: String) -> [String] {
        var out: [String] = [], cur = "", inQuote = false
        for ch in s {
            if ch == "\"" { inQuote.toggle() }
            if ch == "," && !inQuote { out.append(cur); cur = "" } else { cur.append(ch) }
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    /// The type encoding (T attribute) of a property.
    static func propertyType(_ attributes: String) -> String {
        splitAttributes(attributes).first { $0.hasPrefix("T") }.map { String($0.dropFirst()) } ?? "@"
    }
}
