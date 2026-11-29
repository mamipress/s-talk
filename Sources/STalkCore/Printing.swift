import Foundation
import STShim

extension STInterpreter {
    /// Smalltalk printString of any value.
    public func printString(_ v: AnyObject?) -> String { printValue(v, depth: 0, display: false) }
    /// displayString: like printString but strings and symbols without quotes / #.
    public func displayString(_ v: AnyObject?) -> String { printValue(v, depth: 0, display: true) }

    func printValue(_ v: AnyObject?, depth: Int, display: Bool) -> String {
        guard let o = v else { return "nil" }
        if depth > 8 { return "..." }
        switch kindOf(o) {
        case .nilKind: return "nil"
        case .boolean: return o === stTrue ? "true" : "false"
        case .number: return formatNumber(numValue(o)!)
        case .string:
            let s = o as! String
            return display ? s : "'" + s.replacingOccurrences(of: "'", with: "''") + "'"
        case .symbol:
            let s = (o as! STSymbol).name
            return display ? s : "#" + (isPlainSymbol(s) ? s : "'" + s.replacingOccurrences(of: "'", with: "''") + "'")
        case .block: return (o as! STBlock).node.sourceText
        case .array:
            let a = o as! NSArray
            var parts: [String] = []
            for i in 0..<arrayCount(a) { parts.append(printValue(arrayAt(a, i), depth: depth + 1, display: false)) }
            return "#(" + parts.joined(separator: " ") + ")"
        case .dictionary:
            let d = o as! NSDictionary
            var parts: [(String, String)] = []
            for (k, val) in d {
                parts.append((printValue(k as AnyObject, depth: depth + 1, display: false),
                              printValue(fromCollection(val), depth: depth + 1, display: false)))
            }
            parts.sort { $0.0 < $1.0 }
            return "#{" + parts.map { "\($0.0) -> \($0.1)" }.joined(separator: ". ") + "}"
        case .set:
            let s = o as! NSSet
            let parts = s.allObjects.map { printValue(fromCollection($0), depth: depth + 1, display: false) }.sorted()
            return "a Set(" + parts.joined(separator: " ") + ")"
        case .klass: return NSStringFromClass(asClass(o))
        case .structValue: return formatStruct(o as! NSValue)
        case .error: return (o as! STError).fullDescription
        case .ref: return "a Ref(" + printValue((o as! STRef).value, depth: depth + 1, display: false) + ")"
        case .pointer: return (o as! STPointer).description
        case .association:
            let a = o as! STAssociation
            return printValue(a.key, depth: depth + 1, display: false) + "->" + printValue(a.value, depth: depth + 1, display: false)
        case .cfunction: return (o as! STCFunction).description
        case .objcBlock:
            let sig = st_block_signature(Unmanaged.passUnretained(o).toOpaque()).map { String(cString: $0) } ?? "?"
            return "an ObjC block(\(sig))"
        case .sys: return "sys"
        case .transcript: return "Transcript"
        case .smalltalk: return "Smalltalk"
        case .context:
            return (o as! STContextRef).context.map { "thisContext: " + $0.positionDescription } ?? "thisContext"
        case .exceptionSet:
            return (o as! STExceptionSet).classes.map { NSStringFromClass($0) }.joined(separator: ", ")
        case .object:
            if o is NSNull { return "NSNull null" }
            return objcDescription(o)
        }
    }

    /// -description of an arbitrary object, guarded against ObjC exceptions.
    func objcDescription(_ o: AnyObject) -> String {
        var exc: UnsafeMutableRawPointer? = nil
        // A Smalltalk-defined -description may fail; printing must not open the debugger.
        let r = withoutDebugger { st_send_o(Unmanaged.passUnretained(o).toOpaque(), NSSelectorFromString("description"), &exc) }
        if let e = exc {
            Unmanaged<AnyObject>.fromOpaque(e).release()
            return "a " + NSStringFromClass(type(of: o))
        }
        guard let p = r else { return "a " + NSStringFromClass(type(of: o)) }
        let d = Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
        return (d as? String) ?? "a " + NSStringFromClass(type(of: o))
    }

    func isPlainSymbol(_ s: String) -> Bool {
        guard let f = s.unicodeScalars.first else { return false }
        if Lexer.isLetter(f) {
            return s.unicodeScalars.allSatisfy { Lexer.isLetter($0) || Lexer.isDigit($0) || $0 == ":" }
        }
        return s.unicodeScalars.allSatisfy { Lexer.isBinaryChar($0) || $0 == "|" }
    }

    func formatNumber(_ n: Num) -> String {
        switch n {
        case .int(let i): return String(i)
        case .dbl(let d): return formatDouble(d)
        }
    }

    func formatDouble(_ d: Double) -> String {
        if d.isNaN { return "nan" }
        if d.isInfinite { return d > 0 ? "inf" : "-inf" }
        return "\(d)"
    }

    /// Compact form for geometry values: integral values print without a fraction.
    func formatCoord(_ d: Double) -> String {
        if d.rounded() == d && abs(d) < 1e15 { return String(Int64(d)) }
        return formatDouble(d)
    }

    func formatStruct(_ v: NSValue) -> String {
        let enc = String(cString: v.objCType)
        guard let t = try? TypeEncoding.parseType(enc), case .structure(let name, let fields, _) = t else {
            return "an NSValue(\(enc))"
        }
        let (buf, size) = nsValueBytes(v)
        defer { buf.deallocate() }
        guard size == TypeEncoding.layout(t).size else { return "an NSValue(\(enc))" }
        let flat = TypeEncoding.flatten(t)
        var nums: [String] = []
        for (off, ft) in zip(TypeEncoding.flatOffsets(t), flat) {
            if let n = try? Convert.load(ft, from: buf + off, interp: self) { nums.append(formatCoord(numValue(n)?.double ?? 0)) }
            else { nums.append("?") }
        }
        _ = fields
        let n = nums.count
        if (name == "CGPoint" || name == "NSPoint") && n == 2 { return "\(nums[0])@\(nums[1])" }
        if (name == "CGSize" || name == "NSSize") && n == 2 { return "(width: \(nums[0]) height: \(nums[1]))" }
        if (name == "CGRect" || name == "NSRect") && n == 4 { return "(\(nums[0])@\(nums[1]) extent: \(nums[2])@\(nums[3]))" }
        if (name == "_NSRange" || name == "NSRange") && n == 2 { return "(location: \(nums[0]) length: \(nums[1]))" }
        if name == "NSEdgeInsets" && n == 4 { return "(top: \(nums[0]) left: \(nums[1]) bottom: \(nums[2]) right: \(nums[3]))" }
        return "<\(name) " + nums.joined(separator: " ") + ">"
    }

    // MARK: selector suggestions for doesNotUnderstand

    func suggestions(for r: AnyObject, _ sel: String) -> [String] {
        let arity = selectorArity(sel)
        var cands = Set(Primitives.selectors(for: kindOf(r)))
        var cls: AnyClass? = object_getClass(r)
        var hops = 0
        while let c = cls, hops < 12 {
            var count: UInt32 = 0
            if let list = class_copyMethodList(c, &count) {
                for i in 0..<Int(count) {
                    let name = NSStringFromSelector(method_getName(list[i]))
                    if !name.hasPrefix("_") { cands.insert(name) }
                }
                free(list)
            }
            cls = class_getSuperclass(c)
            hops += 1
        }
        let lower = sel.lowercased()
        var scored: [(Int, String)] = []
        for c in cands where selectorArity(c) == arity && c != sel {
            let d = editDistance(lower, c.lowercased(), limit: 3)
            let limit = sel.count <= 4 ? 1 : (sel.count <= 8 ? 2 : 3)
            if d <= limit { scored.append((d, c)) }
        }
        scored.sort { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        return scored.prefix(3).map { $0.1 }
    }

    func editDistance(_ a: String, _ b: String, limit: Int) -> Int {
        let x = Array(a.utf8), y = Array(b.utf8)
        if abs(x.count - y.count) > limit { return limit + 1 }
        var prev = Array(0...y.count)
        var cur = [Int](repeating: 0, count: y.count + 1)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            cur[0] = i
            var best = cur[0]
            for j in 1..<(y.count + 1) {
                cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                best = min(best, cur[j])
            }
            if best > limit { return limit + 1 }
            swap(&prev, &cur)
        }
        return x.isEmpty ? y.count : prev[y.count]
    }
}
