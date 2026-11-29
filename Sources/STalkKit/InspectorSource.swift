import Foundation
import STalkCore
import STShim

/// A value read for an inspector row.
struct InspectorReading {
    var value: AnyObject?
    var raw: Any? = nil
    var display: String? = nil
    /// The place no longer exists (index past the end, key removed): the parent's rows must be rebuilt.
    var missing = false

    static let gone = InspectorReading(value: nil, missing: true)
}

/// Where the value of an inspector row comes from: the owner and how to read it again.
@MainActor
enum InspectorSource {
    /// Nothing to read again (the root, placeholders).
    case fixed
    case property(owner: AnyObject, name: String, attributes: String)
    case slot(owner: AnyObject, name: String)
    case ivar(owner: AnyObject, cls: Runtime.ClassRef, name: String, types: String, offset: Int)
    case element(owner: NSArray, index: Int)
    case member(owner: NSSet, object: AnyObject)
    case entry(owner: NSDictionary, key: AnyObject)
    case mirror(owner: Any, index: Int)

    /// The object the row belongs to (`self` of an expression typed into the row).
    var owner: AnyObject? {
        switch self {
        case .fixed, .mirror: return nil
        case .property(let o, _, _), .slot(let o, _), .ivar(let o, _, _, _, _): return o
        case .element(let a, _): return a
        case .member(let s, _): return s
        case .entry(let d, _): return d
        }
    }

    /// Reads the current value through the same safe paths as the first display.
    func read() -> InspectorReading {
        switch self {
        case .fixed:
            return InspectorReading(value: nil)
        case .property(let o, let name, _):
            let (v, err) = SafeDisplay.kvc(o, name)
            return InspectorReading(value: v, display: err)
        case .slot(let o, let name):
            let (found, v) = STInterpreter.slotValue(of: o, name: name)
            return found ? InspectorReading(value: v) : .gone
        case .ivar(let o, let cls, let name, let types, let offset):
            return InspectorSource.readIvar(o, cls, name, types, offset)
        case .element(let a, let i):
            guard i < a.count else { return .gone }
            let e = a.object(at: i) as AnyObject
            return InspectorReading(value: e === NSNull() ? nil : e)
        case .member(let s, let o):
            return s.contains(o) ? InspectorReading(value: o === NSNull() ? nil : o) : .gone
        case .entry(let d, let k):
            guard let v = d.object(forKey: k) else { return .gone }
            let val = v as AnyObject
            return InspectorReading(value: val === NSNull() ? nil : val)
        case .mirror(let owner, let i):
            let kids = InspectorChildren.mirrorPairs(Mirror(reflecting: owner))
            guard i < kids.count else { return .gone }
            return InspectorReading(value: STalk.bridgeValue(kids[i].value), raw: kids[i].value)
        }
    }

    private static func readIvar(_ o: AnyObject, _ c: Runtime.ClassRef, _ name: String, _ t: String, _ offset: Int) -> InspectorReading {
        let base = Unmanaged.passUnretained(o).toOpaque()
        let p = base + offset
        guard let f = t.first else { return InspectorReading(value: nil, display: "<unknown type>") }
        func num<T>(_ type: T.Type, _ make: (T) -> NSNumber) -> InspectorReading {
            InspectorReading(value: make(p.loadUnaligned(as: T.self)))
        }
        switch f {
        case "@":
            let v = name.withCString { st_object_ivar(base, c, $0) }
            return InspectorReading(value: v.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() })
        case "#":
            let v = p.loadUnaligned(as: UnsafeRawPointer?.self)
            return InspectorReading(value: v.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() })
        case "c": return num(Int8.self) { NSNumber(value: $0) }
        case "C": return num(UInt8.self) { NSNumber(value: $0) }
        case "s": return num(Int16.self) { NSNumber(value: $0) }
        case "S": return num(UInt16.self) { NSNumber(value: $0) }
        case "i": return num(Int32.self) { NSNumber(value: $0) }
        case "I": return num(UInt32.self) { NSNumber(value: $0) }
        case "l", "q": return num(Int64.self) { NSNumber(value: $0) }
        case "L", "Q": return num(UInt64.self) { NSNumber(value: $0) }
        case "f": return num(Float.self) { NSNumber(value: $0) }
        case "d": return num(Double.self) { NSNumber(value: $0) }
        case "B": return InspectorReading(value: p.load(as: UInt8.self) != 0 ? stTrue : stFalse)
        case "^", "*", "?":
            let v = p.loadUnaligned(as: UInt.self)
            return InspectorReading(value: nil, display: v == 0 ? "NULL" : "\(TypeDecoder.name(t)) 0x" + String(v, radix: 16))
        case "{":
            if let enc = knownStructs.first(where: { t.hasPrefix($0.prefix) }) {
                return InspectorReading(value: NSValue(bytes: p, objCType: enc.encoding))
            }
            return InspectorReading(value: nil, display: "<\(TypeDecoder.name(t))>")
        default:
            return InspectorReading(value: nil, display: "<\(TypeDecoder.name(t))>")
        }
    }

    private static let knownStructs: [(prefix: String, encoding: String)] = [
        ("{CGRect=", "{CGRect={CGPoint=dd}{CGSize=dd}}"), ("{CGPoint=", "{CGPoint=dd}"), ("{CGSize=", "{CGSize=dd}"),
        ("{_NSRange=", "{_NSRange=QQ}"), ("{NSEdgeInsets=", "{NSEdgeInsets=dddd}"),
    ]
}
