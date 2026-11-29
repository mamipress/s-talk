import Foundation
import STalkCore

/// Whether an inspector row can be written, and why not.
enum InspectorEditability: Equatable {
    case editable
    case readOnly(String)
}

extension InspectorNode {
    /// A row is editable only when there is a well-defined way to write the value back: a property setter,
    /// a Smalltalk slot, an element of a mutable array or dictionary. Memory is never written directly.
    var editability: InspectorEditability {
        if isGroup { return .readOnly("a group of rows") }
        if let o = source.owner, SafeDisplay.isAwkward(o) { return .readOnly("its object redefines basic methods such as class or description") }
        switch source {
        case .fixed:
            return .readOnly(name == "self" ? "the inspected object itself; edit a row inside it" : "not a stored value")
        case .property(let o, let n, let attributes):
            if TypeDecoder.splitAttributes(attributes).contains("R") { return .readOnly("read-only property") }
            let type = TypeDecoder.propertyType(attributes)
            if type.hasPrefix("@?") { return .readOnly("block property") }
            guard let cls = object_getClass(o), class_getInstanceMethod(cls, NSSelectorFromString(InspectorEdit.setter(n, attributes))) != nil else {
                return .readOnly("property without a setter")
            }
            return .editable
        case .slot:
            return .editable
        case .ivar:
            return .readOnly("instance variable without a setter (memory is not written directly; edit the property instead)")
        case .element(let a, _):
            return a is NSMutableArray ? .editable : .readOnly("element of an immutable array")
        case .member:
            return .readOnly("element of a set")
        case .entry(let d, _):
            return d is NSMutableDictionary ? .editable : .readOnly("value of an immutable dictionary")
        case .mirror:
            return .readOnly("Swift property seen through Mirror (read-only)")
        }
    }

    public var isEditable: Bool { editability == .editable }

    /// Readable declared type of an editable row ("NSDate *", "BOOL"); "any object" for slots and elements.
    var expectedTypeName: String {
        if case .property(_, _, let attributes) = source { return InspectorEdit.typeName(TypeDecoder.propertyType(attributes)) }
        return "any object"
    }
}

/// Checks and writes values typed into inspector rows.
@MainActor
enum InspectorEdit {
    static func setter(_ name: String, _ attributes: String) -> String {
        if let s = TypeDecoder.splitAttributes(attributes).first(where: { $0.hasPrefix("S") }) { return String(s.dropFirst()) }
        return "set" + name.prefix(1).uppercased() + name.dropFirst() + ":"
    }

    static func typeName(_ encoding: String) -> String {
        let n = TypeDecoder.name(encoding)
        return n.hasSuffix(" *") ? String(n.dropLast(2)) : n
    }

    /// The class named in an object type encoding (`@"NSDate"`, `@"NSView<NSCopying>"`); nil for `id` and unknown classes.
    private static func declaredClass(_ encoding: String) -> AnyClass? {
        guard encoding.hasPrefix("@\"") else { return nil }
        let inner = encoding.dropFirst(2).prefix { $0 != "\"" && $0 != "<" }
        return inner.isEmpty ? nil : NSClassFromString(String(inner))
    }

    /// Class test with runtime functions only (no messages to the value).
    private static func isKind(_ o: AnyObject, of cls: AnyClass) -> Bool {
        var c: AnyClass? = object_getClass(o)
        while let k = c { if k === cls { return true }; c = class_getSuperclass(k) }
        return false
    }

    private static func describe(_ v: AnyObject?) -> String {
        guard let o = v else { return "nil" }
        let cls = o === stTrue || o === stFalse ? "Boolean" : object_isClass(o) ? "a class" : object_getClass(o).map(displayClassName) ?? "?"
        return "\(SafeDisplay.text(o)) (\(cls))"
    }

    /// Compares a value with the declared type of the row. Nil if it may be written; otherwise the message.
    /// Slots and collection elements take any object.
    static func mismatch(_ v: AnyObject?, for node: InspectorNode) -> String? {
        guard case .property(_, let name, let attributes) = node.source else { return nil }
        var enc = Substring(TypeDecoder.propertyType(attributes))
        while let f = enc.first, "rnNoORVA".contains(f) { enc = enc.dropFirst() }
        let encoding = String(enc)
        func fail(_ extra: String = "") -> String {
            "Type mismatch: \(name) expects \(typeName(encoding)) but got \(describe(v))\(extra) — not changed"
        }
        switch encoding.first {
        case "@":
            guard let o = v, let cls = declaredClass(encoding) else { return nil }   // nil and `id` are accepted
            return isKind(o, of: cls) ? nil : fail()
        case "#", ":":
            guard v != nil else { return nil }
        case "B":
            // BOOL takes true or false only (the bridge would also take numbers).
            return v === stTrue || v === stFalse ? nil : fail()
        default:
            if v == nil { return fail() }
            if encoding != "c" && encoding != "C" && (v === stTrue || v === stFalse) { return fail() }
        }
        // Numbers (with their ranges), structs, SEL and Class: the same rules as an argument of a call.
        guard let problem = STalk.shared.interpreter.conversionProblem(v, toEncoding: encoding, what: name) else { return nil }
        return fail(problem.contains("out of range") ? ", which is out of range" : "")
    }

    /// Writes through the setter or the collection primitive (type conversion and ObjC exceptions are handled by
    /// the bridge). The caller suppresses the debugger.
    static func write(_ v: AnyObject?, to node: InspectorNode) throws {
        let I = STalk.shared.interpreter
        switch node.source {
        case .property(let o, let name, let attributes):
            _ = try I.send(o, setter(name, attributes), [v])
        case .slot(let o, let name):
            if !STInterpreter.setSlotValue(of: o, name: name, to: v) { throw InspectorEditError(message: "\(name): the object has no such instance variable any more") }
        case .element(let a, let i):
            _ = try I.send(a, "at:put:", [NSNumber(value: i), v])
        case .entry(let d, let k):
            _ = try I.send(d, "at:put:", [k, v])
        default:
            throw InspectorEditError(message: "\(node.name) is not editable")
        }
    }
}

struct InspectorEditError: Error { let message: String }
