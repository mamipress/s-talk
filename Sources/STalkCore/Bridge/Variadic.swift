import Foundation

enum VariadicKind {
    /// printf-style; the Int is the index of the format argument among the fixed arguments.
    case format(Int)
    /// nil-terminated object list (nil is appended automatically).
    case nilTerminated
}

enum Variadic {
    /// Known variadic ObjC methods. Extra arguments are passed with trailing `with:` keywords:
    /// `NSString stringWithFormat: '%d-%@' with: 3 with: 'x'`.
    static let methods: [String: VariadicKind] = [
        "stringWithFormat:": .format(0),
        "initWithFormat:": .format(0),
        "initWithFormat:locale:": .format(0),
        "appendFormat:": .format(0),
        "stringByAppendingFormat:": .format(0),
        "localizedStringWithFormat:": .format(0),
        "predicateWithFormat:": .format(0),
        "raise:format:": .format(1),
        "arrayWithObjects:": .nilTerminated,
        "initWithObjects:": .nilTerminated,
        "setWithObjects:": .nilTerminated,
        "orderedSetWithObjects:": .nilTerminated,
        "dictionaryWithObjectsAndKeys:": .nilTerminated,
        "initWithObjectsAndKeys:": .nilTerminated,
    ]

    /// Known variadic C functions.
    static let functions: [String: VariadicKind] = ["NSLog": .format(0), "printf": .format(0)]

    /// Argument types implied by a printf / NSString format string.
    static func formatTypes(_ fmt: String) throws -> [STType] {
        let c = Array(fmt.unicodeScalars)
        var i = 0
        var out: [STType] = []
        func at(_ k: Int) -> Unicode.Scalar? { k < c.count ? c[k] : nil }
        while i < c.count {
            if c[i] != "%" { i += 1; continue }
            i += 1
            if at(i) == "%" { i += 1; continue }
            // positional %1$@ is not supported
            var j = i
            while let d = at(j), d.properties.numericType != nil, d.isASCII { j += 1 }
            if at(j) == "$" && j > i { throw TypeError(message: "positional format arguments (%n$) are not supported") }
            while let d = at(i), "-+ #0'".unicodeScalars.contains(d) { i += 1 }
            if at(i) == "*" { throw TypeError(message: "'*' width in format strings is not supported") }
            while let d = at(i), d.isASCII, d.properties.numericType != nil { i += 1 }
            if at(i) == "." {
                i += 1
                if at(i) == "*" { throw TypeError(message: "'*' precision in format strings is not supported") }
                while let d = at(i), d.isASCII, d.properties.numericType != nil { i += 1 }
            }
            while let d = at(i), "hlqLztj".unicodeScalars.contains(d) { i += 1 }
            guard let conv = at(i) else { throw TypeError(message: "incomplete format specifier at end of format string") }
            i += 1
            switch conv {
            case "d", "i", "o", "u", "x", "X", "c", "C", "D", "U", "O": out.append(.longlong)
            case "f", "F", "e", "E", "g", "G", "a", "A": out.append(.double)
            case "s": out.append(.cstring)
            case "@", "K": out.append(.object)
            case "p": out.append(.pointer(.void))
            default: throw TypeError(message: "unsupported format conversion '%\(conv)'")
            }
        }
        return out
    }
}

/// Runtime facts for tools (class browser).
public enum STIntrospection {
    /// Whether s-talk treats the ObjC method as variadic (`stringWithFormat:` ...).
    public static func isVariadicSelector(_ selector: String) -> Bool { Variadic.methods[selector] != nil }
}
