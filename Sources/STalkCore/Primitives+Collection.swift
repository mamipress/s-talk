import Foundation

extension Primitives {
    private static func arr(_ r: AnyObject?) -> NSArray { r as! NSArray }

    private static func elements(_ a: NSArray) -> [AnyObject?] { (0..<arrayCount(a)).map { arrayAt(a, $0) } }

    private static func index(_ I: STInterpreter, _ v: AnyObject?, _ count: Int, _ sel: String) throws -> Int {
        let i = try I.argInt(v, sel)
        guard i >= 0 && i < count else {
            throw I.makeError(STIndexOutOfBounds.self, "index \(i) out of bounds for size \(count) (indices are 0-based)")
        }
        return Int(i)
    }

    /// Mutations go through the bridge so that "mutating an immutable array" exceptions are caught.
    private static func mutate(_ I: STInterpreter, _ r: AnyObject?, _ sel: String, _ args: [AnyObject?]) throws {
        _ = try I.send(r, sel, args)
    }

    static func mergeSort(_ a: [AnyObject?], _ le: (AnyObject?, AnyObject?) throws -> Bool) throws -> [AnyObject?] {
        if a.count <= 1 { return a }
        let mid = a.count / 2
        let l = try mergeSort(Array(a[..<mid]), le), r = try mergeSort(Array(a[mid...]), le)
        var out: [AnyObject?] = []
        out.reserveCapacity(a.count)
        var i = 0, j = 0
        while i < l.count && j < r.count {
            if try le(l[i], r[j]) { out.append(l[i]); i += 1 } else { out.append(r[j]); j += 1 }
        }
        out += l[i...]; out += r[j...]
        return out
    }

    private static func sortedElements(_ I: STInterpreter, _ els: [AnyObject?], _ block: AnyObject?, _ sel: String) throws -> [AnyObject?] {
        try mergeSort(els) { x, y in
            if let b = block { return try I.truth(try I.value(of: b, [x, y], sel), sel) }
            return try I.send(x, "<=", [y]) === stTrue
        }
    }

    private static func newArray(_ els: [AnyObject?]) -> NSMutableArray {
        let m = NSMutableArray(capacity: els.count)
        for e in els { m.add(toCollection(e)) }
        return m
    }

    /// Dictionary keys in a deterministic order.
    static func sortedKeys(_ I: STInterpreter, _ d: NSDictionary) -> [AnyObject] {
        let keys = d.allKeys.map { $0 as AnyObject }
        if keys.allSatisfy({ $0 is String }) { return keys.sorted { ($0 as! String) < ($1 as! String) } }
        if keys.allSatisfy({ numValue($0) != nil }) { return keys.sorted { numValue($0)!.double < numValue($1)!.double } }
        return keys.sorted { I.printString($0) < I.printString($1) }
    }

    private static func registerEnumerable(_ t: inout [String: Prim], _ els: @escaping (STInterpreter, AnyObject?) -> [AnyObject?]) {
        t["do:"] = { I, r, a in
            var lp = LoopPool(); defer { lp.end() }
            for e in els(I, r) { _ = try I.value(of: a[0], [e], "do:"); lp.tick() }
            return r
        }
        t["do:separatedBy:"] = { I, r, a in
            var first = true
            for e in els(I, r) {
                if !first { _ = try I.value(of: a[1], [], "do:separatedBy:") }
                first = false
                _ = try I.value(of: a[0], [e], "do:separatedBy:")
            }
            return r
        }
        t["collect:"] = { I, r, a in newArray(try els(I, r).map { try I.value(of: a[0], [$0], "collect:") }) }
        t["select:"] = { I, r, a in newArray(try els(I, r).filter { try I.truth(try I.value(of: a[0], [$0], "select:"), "select:") }) }
        t["reject:"] = { I, r, a in newArray(try els(I, r).filter { !(try I.truth(try I.value(of: a[0], [$0], "reject:"), "reject:")) }) }
        t["detect:"] = { I, r, a in
            for e in els(I, r) where try I.truth(try I.value(of: a[0], [e], "detect:"), "detect:") { return e }
            throw I.makeError(STRuntimeError.self, "detect: found no matching element")
        }
        t["detect:ifNone:"] = { I, r, a in
            for e in els(I, r) where try I.truth(try I.value(of: a[0], [e], "detect:ifNone:"), "detect:ifNone:") { return e }
            return try I.value(of: a[1], [], "detect:ifNone:")
        }
        t["inject:into:"] = { I, r, a in
            var acc = a[0]
            for e in els(I, r) { acc = try I.value(of: a[1], [acc, e], "inject:into:") }
            return acc
        }
        t["allSatisfy:"] = { I, r, a in
            for e in els(I, r) where !(try I.truth(try I.value(of: a[0], [e], "allSatisfy:"), "allSatisfy:")) { return stFalse }
            return stTrue
        }
        t["anySatisfy:"] = { I, r, a in
            for e in els(I, r) where try I.truth(try I.value(of: a[0], [e], "anySatisfy:"), "anySatisfy:") { return stTrue }
            return stFalse
        }
        t["noneSatisfy:"] = { I, r, a in
            for e in els(I, r) where try I.truth(try I.value(of: a[0], [e], "noneSatisfy:"), "noneSatisfy:") { return stFalse }
            return stTrue
        }
        t["count:"] = { I, r, a in makeInt(try els(I, r).filter { try I.truth(try I.value(of: a[0], [$0], "count:"), "count:") }.count) }
        t["includes:"] = { I, r, a in
            for e in els(I, r) where try I.isEqual(e, a[0]) { return stTrue }
            return stFalse
        }
        t["isEmpty"] = { I, r, _ in stBool(els(I, r).isEmpty) }
        t["notEmpty"] = { I, r, _ in stBool(!els(I, r).isEmpty) }
        t["isEmptyOrNil"] = { I, r, _ in stBool(els(I, r).isEmpty) }
        t["ifEmpty:"] = { I, r, a in els(I, r).isEmpty ? try I.value(of: a[0], [], "ifEmpty:") : r }
        t["ifNotEmpty:"] = { I, r, a in els(I, r).isEmpty ? r : try I.value(of: a[0], (a[0] as? STBlock)?.numArgs == 0 ? [] : [r], "ifNotEmpty:") }
        t["size"] = { I, r, _ in makeInt(els(I, r).count) }
        t["sum"] = { I, r, _ in
            var acc: AnyObject? = makeInt(0)
            for e in els(I, r) { acc = try I.send(acc, "+", [e]) }
            return acc
        }
        t["max"] = { I, r, _ in
            var best: AnyObject? = nil
            for e in els(I, r) { if try best == nil || I.send(e, ">", [best]) === stTrue { best = e } }
            return best
        }
        t["min"] = { I, r, _ in
            var best: AnyObject? = nil
            for e in els(I, r) { if try best == nil || I.send(e, "<", [best]) === stTrue { best = e } }
            return best
        }
        t["asArray"] = { I, r, _ in newArray(els(I, r)) }
        t["asSet"] = { I, r, _ in NSMutableSet(array: els(I, r).map { toCollection($0) }) }
        t["sorted"] = { I, r, _ in newArray(try sortedElements(I, els(I, r), nil, "sorted")) }
        t["asSortedArray"] = t["sorted"]
        t["sorted:"] = { I, r, a in newArray(try sortedElements(I, els(I, r), a[0], "sorted:")) }
    }

    static func registerArray(_ t: inout [String: Prim]) {
        registerEnumerable(&t) { _, r in elements(arr(r)) }
        t["size"] = { _, r, _ in makeInt(arrayCount(arr(r))) }
        t["isEmpty"] = { _, r, _ in stBool(arrayCount(arr(r)) == 0) }
        t["notEmpty"] = { _, r, _ in stBool(arrayCount(arr(r)) != 0) }
        t["do:"] = { I, r, a in
            let x = arr(r)
            var lp = LoopPool(); defer { lp.end() }
            var i = 0
            while i < arrayCount(x) { _ = try I.value(of: a[0], [arrayAt(x, i)], "do:"); lp.tick(); i += 1 }
            return r
        }
        t["at:"] = { I, r, a in
            let x = arr(r)
            return arrayAt(x, try index(I, a[0], arrayCount(x), "at:"))
        }
        t["at:ifAbsent:"] = { I, r, a in
            let x = arr(r)
            if let i = intValue(a[0]), i >= 0, i < arrayCount(x) { return arrayAt(x, Int(i)) }
            return try I.value(of: a[1], [], "at:ifAbsent:")
        }
        t["at:put:"] = { I, r, a in
            let x = arr(r)
            let i = try index(I, a[0], arrayCount(x), "at:put:")
            guard x is NSMutableArray else { throw I.makeError(STRuntimeError.self, "at:put: sent to an immutable Array (literal arrays #() are immutable)") }
            try mutate(I, r, "replaceObjectAtIndex:withObject:", [makeInt(i), toCollection(a[1])])
            return a[1]
        }
        t["first"] = { I, r, _ in
            let x = arr(r)
            guard arrayCount(x) > 0 else { throw I.makeError(STIndexOutOfBounds.self, "first sent to an empty collection") }
            return arrayAt(x, 0)
        }
        t["last"] = { I, r, _ in
            let x = arr(r)
            guard arrayCount(x) > 0 else { throw I.makeError(STIndexOutOfBounds.self, "last sent to an empty collection") }
            return arrayAt(x, arrayCount(x) - 1)
        }
        t["first:"] = { I, r, a in newArray(Array(elements(arr(r)).prefix(Int(max(0, try I.argInt(a[0], "first:")))))) }
        t["last:"] = { I, r, a in newArray(Array(elements(arr(r)).suffix(Int(max(0, try I.argInt(a[0], "last:")))))) }
        t["allButFirst"] = { _, r, _ in newArray(Array(elements(arr(r)).dropFirst())) }
        t["allButLast"] = { _, r, _ in newArray(Array(elements(arr(r)).dropLast())) }
        t["doWithIndex:"] = { I, r, a in
            let x = arr(r)
            var i = 0
            while i < arrayCount(x) { _ = try I.value(of: a[0], [arrayAt(x, i), makeInt(i)], "doWithIndex:"); i += 1 }
            return r
        }
        t["withIndexDo:"] = t["doWithIndex:"]
        t["keysAndValuesDo:"] = { I, r, a in
            let x = arr(r)
            var i = 0
            while i < arrayCount(x) { _ = try I.value(of: a[0], [makeInt(i), arrayAt(x, i)], "keysAndValuesDo:"); i += 1 }
            return r
        }
        t["collectWithIndex:"] = { I, r, a in
            newArray(try elements(arr(r)).enumerated().map { try I.value(of: a[0], [$0.element, makeInt($0.offset)], "collectWithIndex:") })
        }
        t["reverseDo:"] = { I, r, a in
            for e in elements(arr(r)).reversed() { _ = try I.value(of: a[0], [e], "reverseDo:") }
            return r
        }
        t["with:collect:"] = { I, r, a in
            guard let other = a[0] as? NSArray, arrayCount(other) == arrayCount(arr(r)) else {
                throw I.makeError(STRuntimeError.self, "with:collect: needs an Array of the same size")
            }
            let x = elements(arr(r)), y = elements(other)
            return newArray(try zip(x, y).map { try I.value(of: a[1], [$0.0, $0.1], "with:collect:") })
        }
        t["indexOf:"] = { I, r, a in
            for (i, e) in elements(arr(r)).enumerated() where try I.isEqual(e, a[0]) { return makeInt(i) }
            return nil
        }
        t[","] = { I, r, a in
            guard let other = a[0] as? NSArray else { throw I.typeError(",", "an Array", a[0]) }
            return newArray(elements(arr(r)) + elements(other))
        }
        t["copyWith:"] = { _, r, a in newArray(elements(arr(r)) + [a[0]]) }
        t["reversed"] = { _, r, _ in newArray(elements(arr(r)).reversed()) }
        t["reverse"] = t["reversed"]
        t["copyFrom:to:"] = { I, r, a in
            let els = elements(arr(r))
            let f = try I.argInt(a[0], "copyFrom:to:"), l = try I.argInt(a[1], "copyFrom:to:")
            if l < f { return NSMutableArray() }
            guard f >= 0, l < els.count else {
                throw I.makeError(STIndexOutOfBounds.self, "copyFrom: \(f) to: \(l) out of bounds for size \(els.count) (0-based, inclusive)")
            }
            return newArray(Array(els[Int(f)...Int(l)]))
        }
        t["add:"] = { I, r, a in try mutate(I, r, "addObject:", [toCollection(a[0])]); return a[0] }
        t["addFirst:"] = { I, r, a in try mutate(I, r, "insertObject:atIndex:", [toCollection(a[0]), makeInt(0)]); return a[0] }
        t["addAll:"] = { I, r, a in
            guard let other = a[0] as? NSArray else { throw I.typeError("addAll:", "an Array", a[0]) }
            try mutate(I, r, "addObjectsFromArray:", [other])
            return a[0]
        }
        t["removeFirst"] = { I, r, _ in
            let x = arr(r)
            guard arrayCount(x) > 0 else { throw I.makeError(STIndexOutOfBounds.self, "removeFirst sent to an empty collection") }
            let e = arrayAt(x, 0)
            try mutate(I, r, "removeObjectAtIndex:", [makeInt(0)])
            return e
        }
        t["removeLast"] = { I, r, _ in
            let x = arr(r)
            guard arrayCount(x) > 0 else { throw I.makeError(STIndexOutOfBounds.self, "removeLast sent to an empty collection") }
            let e = arrayAt(x, arrayCount(x) - 1)
            try mutate(I, r, "removeLastObject", [])
            return e
        }
        t["remove:ifAbsent:"] = { I, r, a in
            for (i, e) in elements(arr(r)).enumerated() where try I.isEqual(e, a[0]) {
                try mutate(I, r, "removeObjectAtIndex:", [makeInt(i)])
                return e
            }
            return try I.value(of: a[1], [], "remove:ifAbsent:")
        }
        t["remove:"] = { I, r, a in
            for (i, e) in elements(arr(r)).enumerated() where try I.isEqual(e, a[0]) {
                try mutate(I, r, "removeObjectAtIndex:", [makeInt(i)])
                return e
            }
            throw I.makeError(STRuntimeError.self, "remove: element \(I.printString(a[0])) not found")
        }
        t["removeAll"] = { I, r, _ in try mutate(I, r, "removeAllObjects", []); return r }
        t["sort"] = { I, r, _ in
            try mutate(I, r, "setArray:", [newArray(try sortedElements(I, elements(arr(r)), nil, "sort"))]); return r
        }
        t["sort:"] = { I, r, a in
            try mutate(I, r, "setArray:", [newArray(try sortedElements(I, elements(arr(r)), a[0], "sort:"))]); return r
        }
    }

    static func registerDictionary(_ t: inout [String: Prim]) {
        func d(_ r: AnyObject?) -> NSDictionary { r as! NSDictionary }
        registerEnumerable(&t) { I, r in sortedKeys(I, d(r)).map { fromCollection(d(r).object(forKey: $0)) } }
        t["size"] = { _, r, _ in makeInt(d(r).count) }
        t["at:"] = { I, r, a in
            guard let k = a[0], let v = d(r).object(forKey: k) else {
                throw I.makeError(STKeyNotFound.self, "key \(I.printString(a[0])) not found")
            }
            return fromCollection(v)
        }
        t["at:ifAbsent:"] = { I, r, a in
            if let k = a[0], let v = d(r).object(forKey: k) { return fromCollection(v) }
            return try I.value(of: a[1], [], "at:ifAbsent:")
        }
        t["at:ifPresent:"] = { I, r, a in
            if let k = a[0], let v = d(r).object(forKey: k) { return try I.value(of: a[1], [fromCollection(v)], "at:ifPresent:") }
            return nil
        }
        t["at:put:"] = { I, r, a in
            guard let k = a[0] else { throw I.makeError(STRuntimeError.self, "dictionary key must not be nil") }
            guard r is NSMutableDictionary else { throw I.makeError(STRuntimeError.self, "at:put: sent to an immutable dictionary") }
            try mutate(I, r, "setObject:forKey:", [toCollection(a[1]), try I.dictKey(k) as AnyObject])
            return a[1]
        }
        t["at:ifAbsentPut:"] = { I, r, a in
            if let k = a[0], let v = d(r).object(forKey: k) { return fromCollection(v) }
            guard let k = a[0] else { throw I.makeError(STRuntimeError.self, "dictionary key must not be nil") }
            let v = try I.value(of: a[1], [], "at:ifAbsentPut:")
            try mutate(I, r, "setObject:forKey:", [toCollection(v), try I.dictKey(k) as AnyObject])
            return v
        }
        t["removeKey:"] = { I, r, a in
            guard let k = a[0], let v = d(r).object(forKey: k) else { throw I.makeError(STKeyNotFound.self, "key \(I.printString(a[0])) not found") }
            try mutate(I, r, "removeObjectForKey:", [k])
            return fromCollection(v)
        }
        t["removeKey:ifAbsent:"] = { I, r, a in
            guard let k = a[0], let v = d(r).object(forKey: k) else { return try I.value(of: a[1], [], "removeKey:ifAbsent:") }
            try mutate(I, r, "removeObjectForKey:", [k])
            return fromCollection(v)
        }
        t["includesKey:"] = { _, r, a in stBool(a[0].map { d(r).object(forKey: $0) != nil } ?? false) }
        t["keys"] = { I, r, _ in newArray(sortedKeys(I, d(r))) }
        t["values"] = { I, r, _ in newArray(sortedKeys(I, d(r)).map { fromCollection(d(r).object(forKey: $0)) }) }
        t["associations"] = { I, r, _ in newArray(sortedKeys(I, d(r)).map { STAssociation($0, fromCollection(d(r).object(forKey: $0))) }) }
        t["keysAndValuesDo:"] = { I, r, a in
            for k in sortedKeys(I, d(r)) { _ = try I.value(of: a[0], [k, fromCollection(d(r).object(forKey: k))], "keysAndValuesDo:") }
            return r
        }
        t["keysDo:"] = { I, r, a in
            for k in sortedKeys(I, d(r)) { _ = try I.value(of: a[0], [k], "keysDo:") }
            return r
        }
        t["associationsDo:"] = { I, r, a in
            for k in sortedKeys(I, d(r)) { _ = try I.value(of: a[0], [STAssociation(k, fromCollection(d(r).object(forKey: k)))], "associationsDo:") }
            return r
        }
        t["collect:"] = { I, r, a in
            let out = NSMutableDictionary()
            for k in sortedKeys(I, d(r)) { out.setObject(toCollection(try I.value(of: a[0], [fromCollection(d(r).object(forKey: k))], "collect:")), forKey: k as! NSCopying) }
            return out
        }
        t["select:"] = { I, r, a in
            let out = NSMutableDictionary()
            for k in sortedKeys(I, d(r)) {
                let v = d(r).object(forKey: k)
                if try I.truth(try I.value(of: a[0], [fromCollection(v)], "select:"), "select:") { out.setObject(v!, forKey: k as! NSCopying) }
            }
            return out
        }
        t["keyAtValue:"] = { I, r, a in
            for k in sortedKeys(I, d(r)) where try I.isEqual(fromCollection(d(r).object(forKey: k)), a[0]) { return k }
            return nil
        }
        t["removeAll"] = { I, r, _ in try mutate(I, r, "removeAllObjects", []); return r }
        t["addAll:"] = { I, r, a in
            guard let other = a[0] as? NSDictionary else { throw I.typeError("addAll:", "a Dictionary", a[0]) }
            try mutate(I, r, "addEntriesFromDictionary:", [other])
            return a[0]
        }
    }

    static func registerSet(_ t: inout [String: Prim]) {
        func s(_ r: AnyObject?) -> NSSet { r as! NSSet }
        registerEnumerable(&t) { I, r in
            return s(r).allObjects.map { fromCollection($0) }.sorted { I.printString($0) < I.printString($1) }
        }
        t["size"] = { _, r, _ in makeInt(s(r).count) }
        t["includes:"] = { _, r, a in stBool(s(r).contains(toCollection(a[0]))) }
        t["add:"] = { I, r, a in try mutate(I, r, "addObject:", [toCollection(a[0])]); return a[0] }
        t["remove:"] = { I, r, a in
            guard s(r).contains(toCollection(a[0])) else { throw I.makeError(STRuntimeError.self, "remove: element \(I.printString(a[0])) not found") }
            try mutate(I, r, "removeObject:", [toCollection(a[0])])
            return a[0]
        }
        t["collect:"] = { I, r, a in
            NSMutableSet(array: try s(r).allObjects.map { toCollection(try I.value(of: a[0], [fromCollection($0)], "collect:")) })
        }
        t["select:"] = { I, r, a in
            NSMutableSet(array: try s(r).allObjects.filter { try I.truth(try I.value(of: a[0], [fromCollection($0)], "select:"), "select:") })
        }
    }
}

