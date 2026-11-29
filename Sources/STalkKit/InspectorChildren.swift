import Foundation
import STalkCore
import STShim

/// Builds inspector children: collection elements, Smalltalk slots, ObjC ivars and properties, Swift Mirror children.
@MainActor
enum InspectorChildren {
    static let maxElements = 500

    static func mayHaveChildren(_ v: AnyObject?, raw: Any?) -> Bool {
        if let r = raw, isSwiftAggregate(r) { return true }
        guard let o = v else { return false }
        if object_isClass(o) || o === stTrue || o === stFalse { return false }
        if SafeDisplay.isAwkward(o) { return true }
        if o is NSNumber || o is NSString || o is STSymbol || o is NSValue || o is NSNull { return false }
        if let a = o as? NSArray { return a.count > 0 }
        if let d = o as? NSDictionary { return d.count > 0 }
        if let s = o as? NSSet { return s.count > 0 }
        return true
    }

    static func isSwiftAggregate(_ r: Any) -> Bool {
        // Class instances are never aggregates; reflecting on them may message the object (see SafeDisplay.isAwkward).
        if type(of: r) is AnyClass { return false }
        let m = Mirror(reflecting: r)
        switch m.displayStyle {
        case .some(.struct), .some(.tuple), .some(.enum): return !m.children.isEmpty
        default: return false
        }
    }

    /// Number of elements of a collection (nil for other values). No messages to awkward objects.
    static func elementCount(_ v: AnyObject?) -> Int? {
        guard let o = v, !object_isClass(o), o !== stTrue, o !== stFalse, !SafeDisplay.isAwkward(o) else { return nil }
        if let a = o as? NSArray { return a.count }
        if let d = o as? NSDictionary { return d.count }
        if let s = o as? NSSet { return s.count }
        return nil
    }

    static func children(of v: AnyObject?, raw: Any?) -> [InspectorNode] {
        if let r = raw, isSwiftAggregate(r) { return mirrorChildren(r) }
        guard let o = v else { return [] }
        let awkward = SafeDisplay.isAwkward(o)
        if !awkward {
            if let a = o as? NSArray { return arrayChildren(a) }
            if let d = o as? NSDictionary { return dictionaryChildren(d) }
            if let s = o as? NSSet { return setChildren(s) }
        }
        var out: [InspectorNode] = []
        if let hook = InspectorHooks.slots {
            let slots = hook(o)
            if !slots.isEmpty {
                // Read again each time the group is rebuilt (a redefined class may have other slots).
                out.append(InspectorNode(group: "Slots") { hook(o).map { InspectorNode(name: $0.0, value: $0.1, source: .slot(owner: o, name: $0.0)) } })
            }
        }
        // Smalltalk-defined classes have no Swift stored properties; Mirror would message an awkward object.
        // (Converting such an object to `Any` already sends it -class.)
        if !awkward {
            let subject: Any = raw ?? o
            let mirror = Mirror(reflecting: subject)
            if !mirror.children.isEmpty || mirror.superclassMirror.map({ !$0.children.isEmpty }) == true {
                out.append(InspectorNode(group: "Swift properties (Mirror)") { mirrorChildren(subject) })
            }
        }
        guard let cls = object_getClass(o), !SafeDisplay.isTaggedPointer(o) else { return out }
        // Walk the class chain, skipping the root class (NSObject / SwiftObject: isa and refcount only).
        for c in Runtime.superclassChain(Runtime.ref(cls)) where Runtime.superclass(c) != nil {
            let ivars = Runtime.ivars(c).filter { !$0.types.isEmpty }
            if !ivars.isEmpty {
                let cname = Runtime.name(c)
                out.append(InspectorNode(group: "Instance variables — \(cname)") {
                    ivars.map { InspectorNode(name: $0.name, source: .ivar(owner: o, cls: c, name: $0.name, types: $0.types, offset: $0.offset)) }
                })
            }
        }
        // KVC looks accessors up through -class: not for awkward objects.
        for c in Runtime.superclassChain(Runtime.ref(cls)) where !awkward && Runtime.superclass(c) != nil {
            let props = uniqueProperties(c).filter { bridgeable(TypeDecoder.propertyType($0.attributes)) }
            if !props.isEmpty {
                let cname = Runtime.name(c)
                out.append(InspectorNode(group: "Properties — \(cname)") {
                    props.map { InspectorNode(name: $0.name, source: .property(owner: o, name: $0.name, attributes: $0.attributes)) }
                })
            }
        }
        return out
    }

    /// Declared properties of a class, one per name: categories redeclare some (NSView `frame` is listed read-only
    /// and read-write); the read-write declaration wins.
    static func uniqueProperties(_ c: Runtime.ClassRef) -> [(name: String, attributes: String)] {
        var out: [(name: String, attributes: String)] = []
        var index: [String: Int] = [:]
        func readOnly(_ attributes: String) -> Bool { TypeDecoder.splitAttributes(attributes).contains("R") }
        for p in Runtime.properties(c) {
            if let i = index[p.name] {
                if readOnly(out[i].attributes) && !readOnly(p.attributes) { out[i] = p }
            } else {
                index[p.name] = out.count
                out.append(p)
            }
        }
        return out
    }

    /// Property types KVC can return as objects (objects, numbers, structs).
    static func bridgeable(_ t: String) -> Bool {
        guard let f = t.first else { return false }
        if "^*?([b".contains(f) { return false }
        if f == "{" {
            // Structs box as NSValue unless they contain bitfields, pointers or unions (checked conservatively).
            let body = t.drop { $0 != "=" }
            return !body.contains("b") && !body.contains("^") && !body.contains("(")
        }
        return true
    }

    private static func arrayChildren(_ a: NSArray) -> [InspectorNode] {
        var out: [InspectorNode] = []
        let n = a.count
        for i in 0..<min(n, maxElements) {
            let e = a.object(at: i) as AnyObject
            out.append(InspectorNode(name: "[\(i)]", value: e === NSNull() ? nil : e, source: .element(owner: a, index: i)))
        }
        if n > maxElements { out.append(InspectorNode(name: "…", value: nil, display: "\(n - maxElements) more elements not shown")) }
        return out
    }

    private static func setChildren(_ s: NSSet) -> [InspectorNode] {
        var out: [InspectorNode] = []
        for (i, e) in s.allObjects.enumerated() {
            if i >= maxElements { out.append(InspectorNode(name: "…", value: nil, display: "\(s.count - maxElements) more elements not shown")); break }
            let o = e as AnyObject
            out.append(InspectorNode(name: "[\(i)]", value: o === NSNull() ? nil : o, source: .member(owner: s, object: o)))
        }
        return out
    }

    private static func dictionaryChildren(_ d: NSDictionary) -> [InspectorNode] {
        var rows: [(String, AnyObject, AnyObject?)] = []
        for (k, v) in d {
            let key = SafeDisplay.text(k as AnyObject)
            let val = v as AnyObject
            rows.append((key, k as AnyObject, val === NSNull() ? nil : val))
            if rows.count >= maxElements { break }
        }
        rows.sort { $0.0 < $1.0 }
        var out = rows.map { InspectorNode(name: $0.0, value: $0.2, source: .entry(owner: d, key: $0.1)) }
        if d.count > maxElements { out.append(InspectorNode(name: "…", value: nil, display: "\(d.count - maxElements) more entries not shown")) }
        return out
    }

    /// Children of a Swift value or object through Mirror (superclass mirrors included), in a stable order.
    static func mirrorPairs(_ m: Mirror) -> [(label: String, value: Any)] {
        var out: [(label: String, value: Any)] = []
        var mirrors: [Mirror] = [m]
        var s = m.superclassMirror
        while let x = s { mirrors.append(x); s = x.superclassMirror }
        for mm in mirrors {
            for (i, c) in mm.children.enumerated() {
                if out.count >= maxElements { return out }
                out.append((c.label ?? "[\(i)]", c.value))
            }
        }
        return out
    }

    static func mirrorChildren(_ subject: Any) -> [InspectorNode] {
        mirrorPairs(Mirror(reflecting: subject)).enumerated().map { i, c in
            InspectorNode(name: c.label, value: STalk.bridgeValue(c.value), raw: c.value, source: .mirror(owner: subject, index: i))
        }
    }
}
