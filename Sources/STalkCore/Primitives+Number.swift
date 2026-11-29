import Foundation

extension Primitives {
    private static func arith(_ I: STInterpreter, _ r: AnyObject?, _ a: [AnyObject?], _ sel: String,
                              _ iop: (Int64, Int64) -> (Int64, Bool), _ dop: (Double, Double) -> Double) throws -> AnyObject? {
        let x = numValue(r)!
        let y = try I.argNum(a[0], sel)
        if case .int(let i) = x, case .int(let j) = y {
            let (v, o) = iop(i, j)
            return o ? makeDouble(dop(Double(i), Double(j))) : makeInt(v)
        }
        return makeDouble(dop(x.double, y.double))
    }

    private static func compare(_ I: STInterpreter, _ r: AnyObject?, _ a: [AnyObject?], _ sel: String) throws -> Int {
        let x = numValue(r)!
        let y = try I.argNum(a[0], sel)
        if case .int(let i) = x, case .int(let j) = y { return i < j ? -1 : (i > j ? 1 : 0) }
        let d = x.double, e = y.double
        return d < e ? -1 : (d > e ? 1 : (d == e ? 0 : 2))
    }

    private static func checkZero(_ I: STInterpreter, _ y: Num) throws {
        switch y {
        case .int(let j): if j == 0 { throw I.makeError(STZeroDivide.self, nil) }
        case .dbl(let d): if d == 0 { throw I.makeError(STZeroDivide.self, nil) }
        }
    }

    private static func unaryD(_ f: @escaping (Double) -> Double) -> Prim {
        { _, r, _ in makeDouble(f(numValue(r)!.double)) }
    }

    private static func toInt(_ I: STInterpreter, _ d: Double, _ sel: String) throws -> AnyObject {
        if d.isNaN || d.isInfinite { throw I.makeError(STRuntimeError.self, "#\(sel): cannot convert \(d) to an integer") }
        if abs(d) < 9.2e18 { return makeInt(Int64(d)) }
        return makeDouble(d)
    }

    static func registerNumber(_ t: inout [String: Prim]) {
        t["+"] = { I, r, a in try arith(I, r, a, "+", { $0.addingReportingOverflow($1) }, +) }
        t["-"] = { I, r, a in try arith(I, r, a, "-", { $0.subtractingReportingOverflow($1) }, -) }
        t["*"] = { I, r, a in try arith(I, r, a, "*", { $0.multipliedReportingOverflow(by: $1) }, *) }
        t["/"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "/")
            try checkZero(I, y)
            if case .int(let i) = x, case .int(let j) = y, j != -1 || i != Int64.min, i % j == 0 { return makeInt(i / j) }
            return makeDouble(x.double / y.double)
        }
        t["//"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "//")
            try checkZero(I, y)
            if case .int(let i) = x, case .int(let j) = y, j != -1 || i != Int64.min {
                var q = i / j
                if (i % j != 0) && ((i < 0) != (j < 0)) { q -= 1 }
                return makeInt(q)
            }
            return try toInt(I, (x.double / y.double).rounded(.down), "//")
        }
        t["\\\\"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "\\\\")
            try checkZero(I, y)
            if case .int(let i) = x, case .int(let j) = y {
                if j == -1 { return makeInt(0) }
                let m = i % j
                return makeInt(m != 0 && ((m < 0) != (j < 0)) ? m + j : m)
            }
            let d = x.double, e = y.double
            return makeDouble(d - (d / e).rounded(.down) * e)
        }
        t["rem:"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "rem:")
            try checkZero(I, y)
            if case .int(let i) = x, case .int(let j) = y { return makeInt(j == -1 ? 0 : i % j) }
            return makeDouble(fmod(x.double, y.double))
        }
        t["quo:"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "quo:")
            try checkZero(I, y)
            if case .int(let i) = x, case .int(let j) = y, j != -1 || i != Int64.min { return makeInt(i / j) }
            return try toInt(I, (x.double / y.double).rounded(.towardZero), "quo:")
        }
        t["<"] = { I, r, a in stBool(try compare(I, r, a, "<") == -1) }
        t[">"] = { I, r, a in stBool(try compare(I, r, a, ">") == 1) }
        t["<="] = { I, r, a in let c = try compare(I, r, a, "<="); return stBool(c == -1 || c == 0) }
        t[">="] = { I, r, a in let c = try compare(I, r, a, ">="); return stBool(c == 1 || c == 0) }
        t["="] = { I, r, a in numValue(a[0]) == nil ? stFalse : stBool(try compare(I, r, a, "=") == 0) }
        t["~="] = { I, r, a in numValue(a[0]) == nil ? stTrue : stBool(try compare(I, r, a, "~=") != 0) }
        t["max:"] = { I, r, a in try compare(I, r, a, "max:") == -1 ? a[0] : r }
        t["min:"] = { I, r, a in try compare(I, r, a, "min:") == 1 ? a[0] : r }
        t["between:and:"] = { I, r, a in
            let lo = try compare(I, r, [a[0]], "between:and:"), hi = try compare(I, r, [a[1]], "between:and:")
            return stBool((lo == 1 || lo == 0) && (hi == -1 || hi == 0))
        }
        t["abs"] = { _, r, _ in
            switch numValue(r)! {
            case .int(let i): return i == Int64.min ? makeDouble(-Double(i)) : makeInt(abs(i))
            case .dbl(let d): return makeDouble(abs(d))
            }
        }
        t["negated"] = { _, r, _ in
            switch numValue(r)! {
            case .int(let i): return i == Int64.min ? makeDouble(-Double(i)) : makeInt(-i)
            case .dbl(let d): return makeDouble(-d)
            }
        }
        t["squared"] = { I, r, _ in try arith(I, r, [r], "squared", { $0.multipliedReportingOverflow(by: $1) }, *) }
        t["sqrt"] = unaryD { $0.squareRoot() }
        t["sin"] = unaryD(sin); t["cos"] = unaryD(cos); t["tan"] = unaryD(tan); t["arcTan"] = unaryD(atan)
        t["exp"] = unaryD(exp); t["ln"] = unaryD(log); t["log"] = unaryD(log10)
        t["log:"] = { I, r, a in makeDouble(log(numValue(r)!.double) / log(try I.argNum(a[0], "log:").double)) }
        t["asFloat"] = { _, r, _ in makeDouble(numValue(r)!.double) }
        t["reciprocal"] = { I, r, _ in
            let x = numValue(r)!
            try checkZero(I, x)
            if case .int(let i) = x, i == 1 || i == -1 { return makeInt(i) }
            return makeDouble(1 / x.double)
        }
        for (name, rule) in [("floor", FloatingPointRoundingRule.down), ("ceiling", .up), ("rounded", .toNearestOrAwayFromZero), ("truncated", .towardZero), ("asInteger", .towardZero)] {
            t[name] = { I, r, _ in
                switch numValue(r)! {
                case .int: return r
                case .dbl(let d): return try toInt(I, d.rounded(rule), name)
                }
            }
        }
        t["roundTo:"] = { I, r, a in
            let q = try I.argNum(a[0], "roundTo:")
            try checkZero(I, q)
            let v = (numValue(r)!.double / q.double).rounded() * q.double
            if case .int = q, case .int = numValue(r)! { return try toInt(I, v, "roundTo:") }
            return makeDouble(v)
        }
        t["isZero"] = { _, r, _ in stBool(numValue(r)!.double == 0) }
        t["even"] = { I, r, _ in stBool(try I.argInt(r, "even") % 2 == 0) }
        t["odd"] = { I, r, _ in stBool(try I.argInt(r, "odd") % 2 != 0) }
        t["sign"] = { _, r, _ in let d = numValue(r)!.double; return makeInt(d > 0 ? 1 : (d < 0 ? -1 : 0)) }
        t["isInteger"] = { _, r, _ in if case .int = numValue(r)! { return stTrue }; return stFalse }
        t["isFloat"] = { _, r, _ in if case .dbl = numValue(r)! { return stTrue }; return stFalse }
        t["isNaN"] = { _, r, _ in stBool(numValue(r)!.double.isNaN) }
        t["asString"] = { I, r, _ in I.printString(r) as NSString }
        t["printString:"] = { I, r, a in
            let radix = try I.argInt(a[0], "printString:")
            guard radix >= 2 && radix <= 36 else { throw I.makeError(STRuntimeError.self, "radix must be between 2 and 36") }
            return String(try I.argInt(r, "printString:"), radix: Int(radix), uppercase: true) as NSString
        }
        t["asCharacter"] = { I, r, _ in
            guard let u = Unicode.Scalar(UInt32(truncatingIfNeeded: try I.argInt(r, "asCharacter"))) else {
                throw I.makeError(STRuntimeError.self, "invalid character code")
            }
            return String(u) as NSString
        }
        t["@"] = { I, r, a in pointValue(numValue(r)!.double, try I.argNum(a[0], "@").double) }
        t["raisedTo:"] = { I, r, a in
            let x = numValue(r)!, y = try I.argNum(a[0], "raisedTo:")
            if case .int(var b) = x, case .int(var e) = y, e >= 0 {
                var acc: Int64 = 1
                var overflow = false
                while e > 0 {
                    if e & 1 == 1 { let (m, o) = acc.multipliedReportingOverflow(by: b); acc = m; overflow = overflow || o }
                    e >>= 1
                    if e > 0 { let (m, o) = b.multipliedReportingOverflow(by: b); b = m; overflow = overflow || o }
                }
                if !overflow { return makeInt(acc) }
            }
            return makeDouble(pow(x.double, y.double))
        }
        t["**"] = t["raisedTo:"]
        t["factorial"] = { I, r, _ in
            let n = try I.argInt(r, "factorial")
            if n < 0 { throw I.makeError(STRuntimeError.self, "factorial of a negative number") }
            var acc: Int64 = 1
            var d = 1.0
            var overflow = false
            if n >= 2 {
                for k in 2...n {
                    d *= Double(k)
                    if !overflow { let (m, o) = acc.multipliedReportingOverflow(by: k); acc = m; overflow = o }
                }
            }
            return overflow ? makeDouble(d) : makeInt(acc)
        }
        t["gcd:"] = { I, r, a in
            var x = (try I.argInt(r, "gcd:")).magnitude, y = (try I.argInt(a[0], "gcd:")).magnitude
            while y != 0 { (x, y) = (y, x % y) }
            return x > UInt64(Int64.max) ? makeDouble(Double(x)) : makeInt(Int64(x))
        }
        t["bitAnd:"] = { I, r, a in makeInt(try I.argInt(r, "bitAnd:") & (try I.argInt(a[0], "bitAnd:"))) }
        t["bitOr:"] = { I, r, a in makeInt(try I.argInt(r, "bitOr:") | (try I.argInt(a[0], "bitOr:"))) }
        // Flags: NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
        t["|"] = { I, r, a in makeInt(try I.argInt(r, "|") | (try I.argInt(a[0], "|"))) }
        t["&"] = { I, r, a in makeInt(try I.argInt(r, "&") & (try I.argInt(a[0], "&"))) }
        t["bitXor:"] = { I, r, a in makeInt(try I.argInt(r, "bitXor:") ^ (try I.argInt(a[0], "bitXor:"))) }
        t["bitShift:"] = { I, r, a in
            let v = try I.argInt(r, "bitShift:"), s = try I.argInt(a[0], "bitShift:")
            return makeInt(s >= 0 ? (s >= 64 ? 0 : v << s) : (s <= -64 ? (v < 0 ? -1 : 0) : v >> -s))
        }
        t["bitInvert"] = { I, r, _ in makeInt(~(try I.argInt(r, "bitInvert"))) }
        t["to:"] = { I, r, a in
            let f = try I.argInt(r, "to:"), l = try I.argInt(a[0], "to:")
            let out = NSMutableArray()
            if f <= l { for i in f...l { out.add(makeInt(i)) } }
            return out
        }
        t["to:do:"] = { I, r, a in
            let b = a[1]
            if let f = intValue(r), let l = intValue(a[0]), case .int = numValue(r)!, case .int = numValue(a[0])! {
                var lp = LoopPool(); defer { lp.end() }
                var i = f
                while i <= l { _ = try I.value(of: b, [makeInt(i)], "to:do:"); lp.tick(); i += 1 }
            } else {
                var x = numValue(r)!.double
                let l = try I.argNum(a[0], "to:do:").double
                while x <= l { _ = try I.value(of: b, [makeDouble(x)], "to:do:"); x += 1 }
            }
            return r
        }
        t["to:by:do:"] = { I, r, a in
            let f = try I.argNum(r, "to:by:do:"), l = try I.argNum(a[0], "to:by:do:"), s = try I.argNum(a[1], "to:by:do:")
            if s.double == 0 { throw I.makeError(STRuntimeError.self, "step must not be zero") }
            var lp = LoopPool(); defer { lp.end() }
            if case .int(var i) = f, case .int(let li) = l, case .int(let si) = s {
                while si > 0 ? i <= li : i >= li {
                    _ = try I.value(of: a[2], [makeInt(i)], "to:by:do:"); lp.tick()
                    let (n, o) = i.addingReportingOverflow(si); if o { break }; i = n
                }
            } else {
                var x = f.double
                while s.double > 0 ? x <= l.double : x >= l.double { _ = try I.value(of: a[2], [makeDouble(x)], "to:by:do:"); lp.tick(); x += s.double }
            }
            return r
        }
        t["timesRepeat:"] = { I, r, a in
            let n = try I.argInt(r, "timesRepeat:")
            var lp = LoopPool(); defer { lp.end() }
            var k: Int64 = 0
            while k < n { _ = try I.value(of: a[0], [], "timesRepeat:"); lp.tick(); k += 1 }
            return r
        }
    }
}
