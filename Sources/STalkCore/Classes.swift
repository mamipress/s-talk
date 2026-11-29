import Foundation
import STShim

/// Slot layout of a Smalltalk-defined class: inherited instance variables first, then its own.
/// Never mutated; when the slots of a class change a new layout replaces it and the old one points to it,
/// so existing instances migrate (by name) the next time a method touches their slots.
final class STLayout {
    let names: [String]
    var successor: STLayout?
    init(_ names: [String]) { self.names = names }
    var current: STLayout { var l = self; while let n = l.successor { l = n }; return l }
}

private let slotsKey = UnsafeRawPointer(UnsafeMutableRawPointer.allocate(byteCount: 1, alignment: 1))

/// Per-instance storage of the instance variables (an associated object of the instance).
final class STSlots: NSObject {
    var layout: STLayout
    var values: [AnyObject?]
    init(_ layout: STLayout) { self.layout = layout; values = [AnyObject?](repeating: nil, count: layout.names.count) }

    /// Brings the values up to date with the newest layout (added slots are nil, removed ones dropped).
    func migrate() {
        let new = layout.current
        guard new !== layout else { return }
        var v = [AnyObject?](repeating: nil, count: new.names.count)
        for (i, n) in new.names.enumerated() { if let j = layout.names.firstIndex(of: n), j < values.count { v[i] = values[j] } }
        values = v
        layout = new
    }

    /// The storage of an object, created on first use if its class is Smalltalk-defined. Nil otherwise.
    static func of(_ obj: AnyObject, create: Bool) -> STSlots? {
        if let s = objc_getAssociatedObject(obj, slotsKey) as? STSlots {
            if s.layout.successor != nil { s.migrate() }
            return s
        }
        guard create, let cls = object_getClass(obj), let info = STClassRegistry.shared.smalltalkInfo(forInstanceOf: cls) else { return nil }
        let s = STSlots(info.layout)
        objc_setAssociatedObject(obj, slotsKey, s, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return s
    }
}

/// A compiled Smalltalk method.
public final class STMethod {
    public let selector: String
    let numArgs: Int
    var frameSize: Int
    var statements: [Node]
    /// Value of a final `^ expr` statement (evaluated without throwing a non-local return).
    var finalReturn: Node?
    var info: CodeInfo
    unowned let owner: STClassInfo
    public let isClassSide: Bool
    let def: MethodDef
    /// True when defined by an `extend` block (class redefinition does not remove it).
    let isExtension: Bool
    public let types: String
    let source: SourceFile
    /// Which file load installed it (stale extension methods of a reloaded file are removed).
    var loadStamp = 0

    init(def: MethodDef, owner: STClassInfo, frameSize: Int, info: CodeInfo, types: String, isExtension: Bool, source: SourceFile) {
        selector = def.selector; numArgs = def.params.count; self.frameSize = frameSize; self.info = info
        self.owner = owner; isClassSide = def.isClassSide; self.def = def; self.types = types
        self.isExtension = isExtension; self.source = source
        if let r = def.body.last as? ReturnNode { statements = Array(def.body.dropLast()); finalReturn = r.value }
        else { statements = def.body; finalReturn = nil }
    }

    /// The method now installed for this class and selector (after a redefinition), or self.
    var currentDefinition: STMethod { owner.method(selector, classSide: isClassSide) ?? self }

    /// Source text of the whole method.
    public var sourceText: String { source.text(def.start, def.end) }
    /// File the method came from (nil for workspace definitions).
    public var file: String? { source.path }
    /// 1-based line of the method's first line.
    public var line: Int { source.lineColumn(def.start).line }
    /// Range in the file as UTF-16 offsets (NSRange units).
    public var utf16Range: NSRange {
        let a = source.utf16Offset(def.start)
        return NSRange(location: a, length: source.utf16Offset(def.end) - a)
    }
}

/// Smalltalk-side information about a class: a Smalltalk-defined class, or an ObjC class with extension methods.
public final class STClassInfo {
    public internal(set) var cls: AnyClass
    public let name: String
    public let isSmalltalkDefined: Bool
    var ownSlots: [String] = []
    var layout = STLayout([])
    var classVars: [String: Binding] = [:]
    var classVarOrder: [String] = []
    public internal(set) var protocols: [String] = []
    public internal(set) var comment: String?
    var instanceMethods: [String: STMethod] = [:]
    var classMethods: [String: STMethod] = [:]
    var trampolines: [String: MethodTrampoline] = [:]
    /// KVC setters (`setX:`) generated for instance variables (replaced silently by Smalltalk methods of that name).
    var autoSetters: Set<String> = []
    var metaTrampolines: [String: MethodTrampoline] = [:]
    weak var interpreter: STInterpreter?
    /// File of the class definition (nil when defined in a workspace or for extended ObjC classes).
    public internal(set) var sourcePath: String?
    /// The class definition last applied (for recompiling when an inherited layout changes).
    var definition: ClassDefNode?

    init(cls: AnyClass, name: String, smalltalk: Bool) { self.cls = cls; self.name = name; isSmalltalkDefined = smalltalk }

    /// Instance variable names including inherited ones.
    public var allSlotNames: [String] { layout.names }
    public var ownSlotNames: [String] { ownSlots }
    public var classVariableNames: [String] { classVarOrder }
    /// Methods defined in Smalltalk, sorted by selector.
    public var methods: [STMethod] {
        (instanceMethods.values.sorted { $0.selector < $1.selector }) + (classMethods.values.sorted { $0.selector < $1.selector })
    }
    public func method(_ selector: String, classSide: Bool = false) -> STMethod? {
        classSide ? classMethods[selector] : instanceMethods[selector]
    }
}

/// All Smalltalk-defined classes and extensions of the process (the ObjC runtime is process-wide). Main thread.
public final class STClassRegistry {
    public static let shared = STClassRegistry()
    private var infos: [ObjectIdentifier: STClassInfo] = [:]
    private var metaInfos: [ObjectIdentifier: STClassInfo] = [:]
    /// Bumped whenever a method table changes (invalidates send-site caches).
    private(set) var epoch = 1
    var isEmpty: Bool { infos.isEmpty }

    /// Information for a class (Smalltalk-defined or extended), if any.
    public func info(_ cls: AnyClass) -> STClassInfo? { infos[ObjectIdentifier(cls)] }
    /// All classes with Smalltalk information, sorted by name.
    public var allInfos: [STClassInfo] { infos.values.sorted { $0.name < $1.name } }

    /// Lookup by raw class pointer (tools that must not message or retain class objects).
    public func info(address: UnsafeRawPointer) -> STClassInfo? { byAddress[UInt(bitPattern: address)] }
    private var byAddress: [UInt: STClassInfo] = [:]

    func register(_ i: STClassInfo) {
        byAddress[UInt(bitPattern: Unmanaged.passUnretained(i.cls as AnyObject).toOpaque())] = i
        infos[ObjectIdentifier(i.cls)] = i
        if let m = object_getClass(i.cls) { metaInfos[ObjectIdentifier(m)] = i }
        changed()
    }

    func changed() { epoch &+= 1; NotificationCenter.default.post(name: STClassRegistry.didChange, object: self) }

    /// Posted (main thread) after any class definition, redefinition or extension.
    public static let didChange = Notification.Name("STClassRegistryDidChange")

    /// The first Smalltalk-defined class at or above `cls` (instances of KVO subclasses included).
    func smalltalkInfo(forInstanceOf cls: AnyClass) -> STClassInfo? {
        var c: AnyClass? = cls
        while let k = c {
            if let i = infos[ObjectIdentifier(k)], i.isSmalltalkDefined { return i }
            c = class_getSuperclass(k)
        }
        return nil
    }

    /// Smalltalk method for a selector, searching `cls` and its superclasses (`cls` may be a metaclass).
    func lookup(_ cls: AnyClass, _ sel: String) -> STMethod? {
        var c: AnyClass? = cls
        while let k = c {
            let id = ObjectIdentifier(k)
            if class_isMetaClass(k) {
                if let i = metaInfos[id], let m = i.classMethods[sel] { return m }
            } else if let i = infos[id], let m = i.instanceMethods[sel] { return m }
            c = class_getSuperclass(k)
        }
        return nil
    }

    /// Smalltalk-defined subclasses of a class (transitively), superclasses before subclasses.
    func smalltalkSubclasses(of cls: AnyClass) -> [STClassInfo] {
        func depth(_ c: AnyClass) -> Int { var d = 0; var k: AnyClass? = c; while let x = k { d += 1; k = class_getSuperclass(x) }; return d }
        return infos.values.filter { i in
            guard i.isSmalltalkDefined, i.cls !== cls else { return false }
            var k: AnyClass? = class_getSuperclass(i.cls)
            while let x = k { if x === cls { return true }; k = class_getSuperclass(x) }
            return false
        }.sorted { depth($0.cls) < depth($1.cls) }
    }

    /// -respondsToSelector: policy for Smalltalk-defined classes: a selector whose Smalltalk method was removed
    /// (its IMP only forwards) counts as implemented only if a superclass implements it.
    func responds(_ obj: AnyObject, _ sel: Selector) -> Int32 {
        let name = NSStringFromSelector(sel)
        var c: AnyClass? = object_getClass(obj)
        var sawOurs = false
        while let k = c {
            if let i = infos[ObjectIdentifier(k)], i.trampolines[name] != nil {
                if i.instanceMethods[name] != nil { return 1 }
                sawOurs = true
            } else if sawOurs, class_getInstanceMethod(k, sel) != nil {
                return 1
            }
            c = class_getSuperclass(k)
        }
        return sawOurs ? 0 : -1
    }
}

// MARK: - hooks called from the shim (KVC to slots, respondsToSelector:)

let slotGetHook: st_slot_get_fn = { obj, key, out in
    let o = Unmanaged<AnyObject>.fromOpaque(obj).takeUnretainedValue()
    let k = Unmanaged<AnyObject>.fromOpaque(key).takeUnretainedValue() as? String ?? ""
    guard let s = STSlots.of(o, create: true), let i = s.layout.names.firstIndex(of: k) else { return false }
    out.pointee = s.values[i].map { Unmanaged.passUnretained($0).toOpaque() }
    return true
}

let slotSetHook: st_slot_set_fn = { obj, key, value in
    let o = Unmanaged<AnyObject>.fromOpaque(obj).takeUnretainedValue()
    let k = Unmanaged<AnyObject>.fromOpaque(key).takeUnretainedValue() as? String ?? ""
    guard let s = STSlots.of(o, create: true), let i = s.layout.names.firstIndex(of: k) else { return false }
    s.values[i] = value.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
    return true
}

/// KVC setter name of an instance variable (`label` -> `setLabel:`).
func setterName(_ slot: String) -> String { "set" + slot.prefix(1).uppercased() + slot.dropFirst() + ":" }

let slotSetterHook: st_setter_fn = { obj, sel, value in
    let o = Unmanaged<AnyObject>.fromOpaque(obj).takeUnretainedValue()
    let name = String(cString: sel)
    guard let s = STSlots.of(o, create: true), let i = s.layout.names.firstIndex(where: { setterName($0) == name }) else { return false }
    s.values[i] = value.map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
    return true
}

let respondsHook: st_responds_fn = { obj, sel in
    STClassRegistry.shared.responds(Unmanaged<AnyObject>.fromOpaque(obj).takeUnretainedValue(), sel)
}

// MARK: - slots and method activation

extension STInterpreter {
    /// Slot storage of the receiver of a method context (cached in the context).
    func loadSlots(_ home: STContext) throws -> STSlots {
        guard let r = home.receiver, let s = STSlots.of(r, create: true) else {
            throw makeError(STRuntimeError.self, "\(printString(home.receiver)) has no instance variables (not an instance of a Smalltalk-defined class)")
        }
        home.slotStore = s
        return s
    }

    /// Assigns a slot; observed objects get KVO change notifications (bindings, observers).
    func assignSlot(_ s: STSlots, _ index: Int, _ name: String, _ v: AnyObject?, _ receiver: AnyObject?) throws {
        guard index < s.values.count else { throw makeError(STRuntimeError.self, "instance variable '\(name)' no longer exists") }
        if let r = receiver, st_observation_info(Unmanaged.passUnretained(r).toOpaque()) != nil {
            let key = name as NSString
            _ = try bridge.sendDirect(r, "willChangeValueForKey:", [key])
            s.values[index] = v
            _ = try bridge.sendDirect(r, "didChangeValueForKey:", [key])
        } else {
            s.values[index] = v
        }
    }

    /// Runs a Smalltalk method. A method without `^` answers self.
    func invokeMethod(_ method: STMethod, _ r: AnyObject?, _ args: [AnyObject?]) throws -> AnyObject? {
        var m = method
        while true {
            try enter()
            let ctx = STContext(code: m.info, frameSize: m.frameSize, outer: nil, receiver: r, home: nil, sender: current)
            ctx.method = m
            for i in 0..<min(args.count, m.numArgs) { ctx.temps[i] = args[i] }
            current = ctx
            defer { current = ctx.sender; ctx.sender = nil; ctx.alive = false; depth -= 1 }
            do {
                for s in m.statements {
                    if debugStepping { try debugStatement(s, ctx) }
                    _ = try s.eval(self, ctx)
                }
                if let f = m.finalReturn {
                    if debugStepping { try debugStatement(m.def.body.last!, ctx) }
                    return try f.eval(self, ctx)
                }
                return r
            } catch Unwind.nonLocalReturn(let v, let home) where home === ctx {
                return v
            } catch {
                switch debugFrameAction(error, ctx) {
                case .none: throw error
                case .restart: m = m.currentDefinition; continue
                case .returnValue(let v): return v
                }
            }
        }
    }

    /// Cached Smalltalk-method lookup for a send site.
    @inline(__always) func smalltalkMethod(_ obj: AnyObject, _ site: SendSite) -> STMethod? {
        let reg = STClassRegistry.shared
        if reg.isEmpty { return nil }
        guard let cls = object_getClass(obj) else { return nil }
        if site.mEpoch == reg.epoch, let c = site.mClass, c === cls { return site.mMethod }
        let m = reg.lookup(cls, site.selector)
        site.mClass = cls; site.mEpoch = reg.epoch; site.mMethod = m
        return m
    }
}
