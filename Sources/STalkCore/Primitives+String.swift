import Foundation

extension Primitives {
    private static func str(_ r: AnyObject?) -> NSString { r as! NSString }

    /// Characters (as 1-length strings, by UTF-16 index like NSString).
    private static func chars(_ s: NSString) -> [AnyObject?] {
        (0..<s.length).map { s.substring(with: NSRange(location: $0, length: 1)) as NSString }
    }

    private static func index(_ I: STInterpreter, _ v: AnyObject?, _ count: Int, _ sel: String) throws -> Int {
        let i = try I.argInt(v, sel)
        guard i >= 0 && i < count else {
            throw I.makeError(STIndexOutOfBounds.self, "index \(i) out of bounds for size \(count) (indices are 0-based)")
        }
        return Int(i)
    }

    static func parseNumber(_ s: String) -> AnyObject? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let src = SourceFile(name: "asNumber", text: t)
        guard let toks = try? Lexer(src).tokenize() else { return nil }
        if toks.count == 2, toks[0].kind == .integer || toks[0].kind == .float { return toks[0].value }
        if toks.count == 3, toks[0].kind == .binary, toks[0].text == "-", toks[1].kind == .integer || toks[1].kind == .float {
            switch numValue(toks[1].value) {
            case .int(let i): return makeInt(-i)
            case .dbl(let d): return makeDouble(-d)
            case nil: return nil
            }
        }
        return nil
    }

    static func registerString(_ t: inout [String: Prim]) {
        t[","] = { I, r, a in
            if let s = a[0] as? String { return (str(r) as String + s) as NSString }
            if let s = a[0] as? STSymbol { return (str(r) as String + s.name) as NSString }
            throw I.typeError(",", "a String", a[0])
        }
        t["size"] = { _, r, _ in makeInt(str(r).length) }
        t["at:"] = { I, r, a in
            let s = str(r)
            return s.substring(with: NSRange(location: try index(I, a[0], s.length, "at:"), length: 1)) as NSString
        }
        t["first"] = { I, r, _ in
            let s = str(r)
            guard s.length > 0 else { throw I.makeError(STIndexOutOfBounds.self, "first sent to an empty string") }
            return s.substring(to: 1) as NSString
        }
        t["last"] = { I, r, _ in
            let s = str(r)
            guard s.length > 0 else { throw I.makeError(STIndexOutOfBounds.self, "last sent to an empty string") }
            return s.substring(from: s.length - 1) as NSString
        }
        t["isEmpty"] = { _, r, _ in stBool(str(r).length == 0) }
        t["notEmpty"] = { _, r, _ in stBool(str(r).length != 0) }
        t["isEmptyOrNil"] = { _, r, _ in stBool(str(r).length == 0) }
        t["="] = { _, r, a in stBool((a[0] as? String).map { str(r).isEqual(to: $0) } ?? false) }
        t["<"] = { I, r, a in stBool(str(r).compare(try I.argString(a[0], "<")) == .orderedAscending) }
        t[">"] = { I, r, a in stBool(str(r).compare(try I.argString(a[0], ">")) == .orderedDescending) }
        t["<="] = { I, r, a in stBool(str(r).compare(try I.argString(a[0], "<=")) != .orderedDescending) }
        t[">="] = { I, r, a in stBool(str(r).compare(try I.argString(a[0], ">=")) != .orderedAscending) }
        t["asSymbol"] = { _, r, _ in STSymbol.intern(str(r) as String) }
        t["asString"] = { _, r, _ in r }
        t["asUppercase"] = { _, r, _ in str(r).uppercased as NSString }
        t["asLowercase"] = { _, r, _ in str(r).lowercased as NSString }
        t["asNumber"] = { _, r, _ in parseNumber(str(r) as String) }
        t["asInteger"] = { _, r, _ in
            guard let n = parseNumber(str(r) as String) else { return nil }
            if case .dbl(let d)? = numValue(n) { return abs(d) < 9.2e18 ? makeInt(Int64(d)) : n }
            return n
        }
        t["reversed"] = { _, r, _ in String((str(r) as String).reversed()) as NSString }
        t["reverse"] = t["reversed"]
        t["trimmed"] = { _, r, _ in str(r).trimmingCharacters(in: .whitespacesAndNewlines) as NSString }
        t["trimSeparators"] = t["trimmed"]
        t["includesSubstring:"] = { I, r, a in stBool(str(r).contains(try I.argString(a[0], "includesSubstring:"))) }
        t["beginsWith:"] = { I, r, a in stBool(str(r).hasPrefix(try I.argString(a[0], "beginsWith:"))) }
        t["endsWith:"] = { I, r, a in stBool(str(r).hasSuffix(try I.argString(a[0], "endsWith:"))) }
        t["indexOf:"] = { I, r, a in
            let rg = str(r).range(of: try I.argString(a[0], "indexOf:"))
            return rg.location == NSNotFound ? nil : makeInt(rg.location)
        }
        t["occurrencesOf:"] = { I, r, a in
            let needle = try I.argString(a[0], "occurrencesOf:")
            guard !needle.isEmpty else { return makeInt(0) }
            return makeInt((str(r) as String).components(separatedBy: needle).count - 1)
        }
        t["copyFrom:to:"] = { I, r, a in
            let s = str(r)
            let f = try I.argInt(a[0], "copyFrom:to:"), l = try I.argInt(a[1], "copyFrom:to:")
            if l < f { return "" as NSString }
            guard f >= 0, l < s.length else {
                throw I.makeError(STIndexOutOfBounds.self, "copyFrom: \(f) to: \(l) out of bounds for size \(s.length) (0-based, inclusive)")
            }
            return s.substring(with: NSRange(location: Int(f), length: Int(l - f + 1))) as NSString
        }
        t["copyReplaceAll:with:"] = { I, r, a in
            str(r).replacingOccurrences(of: try I.argString(a[0], "copyReplaceAll:with:"), with: try I.argString(a[1], "copyReplaceAll:with:")) as NSString
        }
        t["substrings"] = { _, r, _ in
            NSMutableArray(array: (str(r) as String).split(whereSeparator: { $0.isWhitespace }).map { String($0) as NSString })
        }
        t["substrings:"] = { I, r, a in
            let seps = CharacterSet(charactersIn: try I.argString(a[0], "substrings:"))
            return NSMutableArray(array: str(r).components(separatedBy: seps).filter { !$0.isEmpty }.map { $0 as NSString })
        }
        t["lines"] = { _, r, _ in
            var out: [NSString] = []
            (str(r) as String).enumerateLines { l, _ in out.append(l as NSString) }
            return NSMutableArray(array: out)
        }
        t["join:"] = { I, r, a in
            guard let arr = a[0] as? NSArray else { throw I.typeError("join:", "an Array", a[0]) }
            return (0..<arrayCount(arr)).map { I.displayString(arrayAt(arr, $0)) }.joined(separator: str(r) as String) as NSString
        }
        t["asArray"] = { _, r, _ in NSMutableArray(array: chars(str(r)).map { $0! }) }
        t["do:"] = { I, r, a in
            for c in chars(str(r)) { _ = try I.value(of: a[0], [c], "do:") }
            return r
        }
        t["collect:"] = { I, r, a in
            var out = ""
            var allStrings = true
            var results: [AnyObject?] = []
            for c in chars(str(r)) {
                let v = try I.value(of: a[0], [c], "collect:")
                results.append(v)
                if let s = v as? String { out += s } else { allStrings = false }
            }
            return allStrings ? out as NSString : NSMutableArray(array: results.map { toCollection($0) })
        }
        t["select:"] = { I, r, a in
            var out = ""
            for c in chars(str(r)) where try I.truth(try I.value(of: a[0], [c], "select:"), "select:") { out += c as! String }
            return out as NSString
        }
        t["detect:ifNone:"] = { I, r, a in
            for c in chars(str(r)) where try I.truth(try I.value(of: a[0], [c], "detect:ifNone:"), "detect:ifNone:") { return c }
            return try I.value(of: a[1], [], "detect:ifNone:")
        }
        t["inject:into:"] = { I, r, a in
            var acc = a[0]
            for c in chars(str(r)) { acc = try I.value(of: a[1], [acc, c], "inject:into:") }
            return acc
        }
        t["includes:"] = { I, r, a in stBool(str(r).contains(try I.argString(a[0], "includes:"))) }
        t["isString"] = { _, _, _ in stTrue }
        t["displayString"] = { _, r, _ in r }
        t["format:"] = { I, r, a in
            // '{1} and {2}' format: {x. y}   (placeholders are 1-based like Pharo)
            guard let arr = a[0] as? NSArray else { throw I.typeError("format:", "an Array", a[0]) }
            var s = str(r) as String
            for i in 0..<arrayCount(arr) { s = s.replacingOccurrences(of: "{\(i + 1)}", with: I.displayString(arrayAt(arr, i))) }
            return s as NSString
        }
    }

    static func registerSymbol(_ t: inout [String: Prim]) {
        t["asString"] = { _, r, _ in (r as! STSymbol).name as NSString }
        t["asSymbol"] = { _, r, _ in r }
        t["size"] = { _, r, _ in makeInt((r as! STSymbol).name.utf16.count) }
        t["numArgs"] = { _, r, _ in makeInt((r as! STSymbol).numArgs) }
        t["="] = { _, r, a in stBool(r === a[0]) }
        t[","] = { I, r, a in ((r as! STSymbol).name + (try I.argString(a[0], ","))) as NSString }
        t["value:"] = { I, r, a in try I.send(a[0], (r as! STSymbol).name, []) }
        t["value:value:"] = { I, r, a in try I.send(a[0], (r as! STSymbol).name, [a[1]]) }
        t["isSymbol"] = { _, _, _ in stTrue }
    }
}
