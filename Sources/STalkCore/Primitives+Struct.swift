import Foundation

extension Primitives {
    /// Struct name and scalar fields (as doubles) of an NSValue.
    static func structInfo(_ I: STInterpreter, _ r: AnyObject?) -> (name: String, values: [Double]) {
        let v = r as! NSValue
        let enc = String(cString: v.objCType)
        guard let t = try? TypeEncoding.parseType(enc), case .structure(let name, _, _) = t else { return ("?", []) }
        let (buf, size) = nsValueBytes(v)
        defer { buf.deallocate() }
        guard size == TypeEncoding.layout(t).size else { return (name, []) }
        var vals: [Double] = []
        for (off, ft) in zip(TypeEncoding.flatOffsets(t), TypeEncoding.flatten(t)) {
            let n = (try? Convert.load(ft, from: buf + off, interp: I)).flatMap { numValue($0)?.double } ?? .nan
            vals.append(n)
        }
        return (name, vals)
    }

    private static func isPoint(_ n: String) -> Bool { n == "CGPoint" || n == "NSPoint" }
    private static func isSize(_ n: String) -> Bool { n == "CGSize" || n == "NSSize" }
    private static func isRect(_ n: String) -> Bool { n == "CGRect" || n == "NSRect" }
    private static func isRange(_ n: String) -> Bool { n == "_NSRange" || n == "NSRange" }

    private static func num(_ d: Double) -> AnyObject { d.rounded() == d && abs(d) < 9e15 ? makeInt(Int64(d)) : makeDouble(d) }

    private static func field(_ name: String, _ pick: @escaping (String, [Double]) -> AnyObject?) -> Prim {
        { I, r, _ in
            let (n, v) = structInfo(I, r)
            if let x = pick(n, v) { return x }
            throw I.makeError(STMessageNotUnderstood.self, "\(I.printString(r)) (\(n)) does not understand #\(name)")
        }
    }

    private static func pointArg(_ I: STInterpreter, _ v: AnyObject?, _ sel: String) throws -> (Double, Double) {
        if let n = numValue(v) { return (n.double, n.double) }
        if v is NSValue {
            let (n, f) = structInfo(I, v)
            if (isPoint(n) || isSize(n)) && f.count == 2 { return (f[0], f[1]) }
        }
        throw I.typeError(sel, "a Point or a number", v)
    }

    static func registerStruct(_ t: inout [String: Prim]) {
        t["x"] = field("x") { n, v in isPoint(n) || isRect(n) ? num(v[0]) : nil }
        t["y"] = field("y") { n, v in isPoint(n) || isRect(n) ? num(v[1]) : nil }
        t["width"] = field("width") { n, v in isSize(n) ? num(v[0]) : (isRect(n) ? num(v[2]) : nil) }
        t["height"] = field("height") { n, v in isSize(n) ? num(v[1]) : (isRect(n) ? num(v[3]) : nil) }
        t["origin"] = field("origin") { n, v in isRect(n) ? pointValue(v[0], v[1]) : nil }
        t["size"] = field("size") { n, v in isRect(n) ? sizeValue(v[2], v[3]) : nil }
        t["extent"] = field("extent") { n, v in isRect(n) ? pointValue(v[2], v[3]) : nil }
        t["corner"] = field("corner") { n, v in isRect(n) ? pointValue(v[0] + v[2], v[1] + v[3]) : nil }
        t["location"] = field("location") { n, v in isRange(n) ? num(v[0]) : nil }
        t["length"] = field("length") { n, v in isRange(n) ? num(v[1]) : nil }
        t["top"] = field("top") { n, v in n == "NSEdgeInsets" ? num(v[0]) : nil }
        t["left"] = field("left") { n, v in n == "NSEdgeInsets" ? num(v[1]) : nil }
        t["bottom"] = field("bottom") { n, v in n == "NSEdgeInsets" ? num(v[2]) : nil }
        t["right"] = field("right") { n, v in n == "NSEdgeInsets" ? num(v[3]) : nil }
        t["asArray"] = { I, r, _ in NSMutableArray(array: structInfo(I, r).values.map { num($0) }) }
        for (op, f) in [("+", { (a: Double, b: Double) in a + b }), ("-", { $0 - $1 }), ("*", { $0 * $1 }), ("/", { $0 / $1 })] {
            t[op] = { I, r, a in
                let (n, v) = structInfo(I, r)
                guard isPoint(n) || isSize(n), v.count == 2 else { throw I.dnu(r, op) }
                let (x, y) = try pointArg(I, a[0], op)
                if op == "/" && (x == 0 || y == 0) { throw I.makeError(STZeroDivide.self, nil) }
                return isPoint(n) ? pointValue(f(v[0], x), f(v[1], y)) : sizeValue(f(v[0], x), f(v[1], y))
            }
        }
        t["extent:"] = { I, r, a in
            let (n, v) = structInfo(I, r)
            guard isPoint(n) else { throw I.dnu(r, "extent:") }
            let (w, h) = try pointArg(I, a[0], "extent:")
            return rectValue(v[0], v[1], w, h)
        }
        t["corner:"] = { I, r, a in
            let (n, v) = structInfo(I, r)
            guard isPoint(n) else { throw I.dnu(r, "corner:") }
            let (x2, y2) = try pointArg(I, a[0], "corner:")
            return rectValue(v[0], v[1], x2 - v[0], y2 - v[1])
        }
        t["containsPoint:"] = { I, r, a in
            let (n, v) = structInfo(I, r)
            guard isRect(n) else { throw I.dnu(r, "containsPoint:") }
            let (x, y) = try pointArg(I, a[0], "containsPoint:")
            return stBool(x >= v[0] && y >= v[1] && x < v[0] + v[2] && y < v[1] + v[3])
        }
    }
}
