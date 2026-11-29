import Foundation
import STalkCore
import STShim

/// Safe, bounded text for arbitrary values (inspector rows). printString goes through the bridge,
/// which catches ObjC exceptions in -description.
@MainActor
enum SafeDisplay {
    static let limit = 240

    /// Displays never open the debugger (a failing Smalltalk -description is not the user's error here).
    static func text(_ v: AnyObject?) -> String {
        STalk.shared.interpreter.withoutDebugger { unsafeText(v) }
    }

    private static func unsafeText(_ v: AnyObject?) -> String {
        guard let o = v else { return "nil" }
        if isAwkward(o) { return "a " + className(o) }
        var s: String
        if let a = o as? NSArray, a.count > 40 {
            s = "\(className(o)) (\(a.count) elements)"
        } else if let d = o as? NSDictionary, d.count > 40 {
            s = "\(className(o)) (\(d.count) entries)"
        } else if let st = o as? NSSet, st.count > 40 {
            s = "\(className(o)) (\(st.count) elements)"
        } else if let str = o as? NSString, str.length > limit * 2 {
            s = STalk.shared.interpreter.printString(str.substring(to: limit * 2) as NSString) + "…"
        } else {
            s = STalk.shared.interpreter.printString(o)
        }
        s = s.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
        if s.count > limit { s = String(s.prefix(limit)) + "…" }
        return s
    }

    static func className(_ v: AnyObject?) -> String {
        guard let o = v else { return "UndefinedObject" }
        if object_isClass(o) { return NSStringFromClass(object_getClass(o)!) }
        if o === stTrue || o === stFalse { return "Boolean" }
        guard let c = object_getClass(o) else { return "?" }
        return NSStringFromClass(c)
    }

    /// Basic introspection methods that Swift casts, `Mirror` and printing send to an object.
    private static let basics = ["class", "isKindOfClass:", "isMemberOfClass:", "superclass", "isProxy", "conformsToProtocol:",
                                 "respondsToSelector:", "hash", "isEqual:", "description", "debugDescription"]

    /// True when the object's class (or a superclass) defines one of the basic introspection methods in Smalltalk.
    /// Tools then use only the ObjC runtime on it: a Swift cast or `Mirror` would message it, and a failing `-class`
    /// crashes Swift reflection. Uses only runtime functions (no messages).
    static func isAwkward(_ o: AnyObject) -> Bool {
        if object_isClass(o) || o === stTrue || o === stFalse || isTaggedPointer(o) { return false }
        var c: AnyClass? = object_getClass(o)
        while let k = c {
            if let info = STClassRegistry.shared.info(k), basics.contains(where: { info.method($0) != nil }) { return true }
            c = class_getSuperclass(k)
        }
        return false
    }

    /// True for tagged-pointer objects (no ivar storage to read).
    static func isTaggedPointer(_ o: AnyObject) -> Bool {
        let p = UInt(bitPattern: Unmanaged.passUnretained(o).toOpaque())
        #if arch(arm64)
        return p & (UInt(1) << 63) != 0
        #else
        return p & 1 != 0
        #endif
    }

    /// Reads `key` with KVC inside the shim's @try. A raising getter gives "<error: reason>".
    static func kvc(_ o: AnyObject, _ key: String) -> (value: AnyObject?, error: String?) {
        var exc: UnsafeMutableRawPointer? = nil
        // A Smalltalk-defined getter may fail: reading for display must not open the debugger.
        let r = STalk.shared.interpreter.withoutDebugger { key.withCString { st_value_for_key(Unmanaged.passUnretained(o).toOpaque(), $0, &exc) } }
        if let e = exc {
            let reason = st_exception_reason(e).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() as? String ?? "?" } ?? "exception"
            Unmanaged<AnyObject>.fromOpaque(e).release()
            return (nil, "<error: \(reason)>")
        }
        return (r.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }, nil)
    }
}
