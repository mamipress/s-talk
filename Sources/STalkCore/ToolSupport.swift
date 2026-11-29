import Foundation

/// Helpers for tools that read and write values of live objects (the inspector).
extension STInterpreter {
    /// The value of one instance variable of an instance of a Smalltalk-defined class.
    public static func slotValue(of obj: AnyObject, name: String) -> (found: Bool, value: AnyObject?) {
        guard let s = STSlots.of(obj, create: true), let i = s.layout.names.firstIndex(of: name), i < s.values.count else { return (false, nil) }
        return (true, s.values[i])
    }

    /// Stores into an instance variable of an instance of a Smalltalk-defined class. False if there is no such slot.
    @discardableResult
    public static func setSlotValue(of obj: AnyObject, name: String, to value: AnyObject?) -> Bool {
        guard let s = STSlots.of(obj, create: true), let i = s.layout.names.firstIndex(of: name), i < s.values.count else { return false }
        s.values[i] = value
        return true
    }

    /// Checks that `value` converts to the ObjC type `encoding` exactly as an argument of a call would (numbers and
    /// their ranges, BOOL, structs, SEL, Class). Nothing is called. Nil if it converts, otherwise the reason.
    public func conversionProblem(_ value: AnyObject?, toEncoding encoding: String, what: String) -> String? {
        let type: STType
        do { type = try TypeEncoding.parseType(encoding) } catch { return "\(what) has a type that cannot be converted (\(encoding))" }
        let size = max(TypeEncoding.layout(type).size, 16)
        let buf = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        let state = CallState(self, what: what)
        defer { state.cleanup(); buf.deallocate() }
        do {
            try withoutDebugger { try Convert.store(value, as: type, to: buf, state: state) }
            return nil
        } catch let e as STError {
            return e.effectiveMessageText
        } catch {
            return "\(error)"
        }
    }
}
