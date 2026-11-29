import Foundation
import STShim
import CoreGraphics

/// Canonical Smalltalk booleans (CFBoolean singletons, compared by identity).
public let stTrue: AnyObject = kCFBooleanTrue
public let stFalse: AnyObject = kCFBooleanFalse

/// A class object as AnyClass. Swift's cast fails for classes created at run time below Swift classes; their class
/// object is their Swift metadata, so a bit cast is right for them (but not for ObjC classes, whose metatype is a wrapper).
@inline(__always) func asClass(_ o: AnyObject) -> AnyClass {
    if let c = o as? AnyClass { return c }
    return unsafeBitCast(o, to: AnyClass.self)
}

func isSubclass(_ c: AnyClass, of p: AnyClass) -> Bool {
    var k: AnyClass? = c
    while let x = k { if x === p { return true }; k = class_getSuperclass(x) }
    return false
}

@inline(__always) func stBool(_ b: Bool) -> AnyObject { b ? stTrue : stFalse }
@inline(__always) func isBoolean(_ o: AnyObject?) -> Bool { o === stTrue || o === stFalse }

/// Interned symbol. Passed as itself for `id` arguments and as a SEL for `:` arguments.
@objc(STSymbol) public final class STSymbol: NSObject, NSCopying {
    @objc public let name: String
    private static var table: [String: STSymbol] = [:]

    private init(name: String) { self.name = name; super.init() }
    public override init() { self.name = ""; super.init() }

    public static func intern(_ name: String) -> STSymbol {
        if let s = table[name] { return s }
        let s = STSymbol(name: name)
        table[name] = s
        return s
    }
    public func copy(with zone: NSZone? = nil) -> Any { self }
    public override var description: String { name }
    public var numArgs: Int { selectorArity(name) }
}

/// Number of arguments a selector takes.
func selectorArity(_ sel: String) -> Int {
    guard let f = sel.unicodeScalars.first else { return 0 }
    if CharacterSet.letters.contains(f) || f == "_" { return sel.filter { $0 == ":" }.count }
    return 1
}

/// A Smalltalk block closure.
@objc(STBlock) public final class STBlock: NSObject {
    let node: BlockNode
    let outer: STContext
    let receiver: AnyObject?
    let home: STContext
    weak var interpreter: STInterpreter?
    /// ObjC block signature given with `asBlock:`.
    var signature: String?

    init(node: BlockNode, outer: STContext, receiver: AnyObject?, home: STContext, interpreter: STInterpreter) {
        self.node = node; self.outer = outer; self.receiver = receiver; self.home = home
        self.interpreter = interpreter
        super.init()
    }
    public var numArgs: Int { node.params.count }
    public override var description: String { node.sourceText }

    /// Runs the block from a host callback (e.g. a control action), with callback error routing (DESIGN 3.5).
    /// Missing arguments are nil, extra ones are dropped.
    @discardableResult
    public func callFromHost(_ args: [AnyObject?] = []) -> AnyObject? {
        interpreter?.callbackValue(self, args)
    }
}

/// Opaque C pointer with an optional pointee type.
@objc(STPointer) public final class STPointer: NSObject {
    public let address: UnsafeMutableRawPointer?
    let pointee: STType
    init(_ address: UnsafeMutableRawPointer?, pointee: STType) { self.address = address; self.pointee = pointee; super.init() }
    public override init() { address = nil; pointee = .void; super.init() }
    public override var description: String {
        address.map { "a Pointer(0x" + String(UInt(bitPattern: $0), radix: 16) + ")" } ?? "a Pointer(NULL)"
    }
}

/// Out-parameter cell: pass `STRef new` where the API expects `T *`; read with `value`.
@objc(STRef) public final class STRef: NSObject {
    @objc public var value: AnyObject?
    public override init() { super.init() }
    init(_ v: AnyObject?) { value = v; super.init() }
}

@objc(STAssociation) public final class STAssociation: NSObject {
    @objc public let key: AnyObject?
    @objc public var value: AnyObject?
    init(_ k: AnyObject?, _ v: AnyObject?) { key = k; value = v; super.init() }
    public override init() { key = nil; super.init() }
}

/// `Error, ZeroDivide` style set of exception classes for on:do:.
@objc(STExceptionSet) public final class STExceptionSet: NSObject {
    var classes: [AnyClass] = []
    public override init() { super.init() }
}

/// Wrapper exposing a context to Smalltalk as `thisContext`.
@objc(STContextRef) public final class STContextRef: NSObject {
    let context: STContext?
    init(_ c: STContext) { context = c; super.init() }
    public override init() { context = nil; super.init() }
}

@objc(STSys) public final class STSys: NSObject {}
/// The answer to `nil class` (nil itself stays Swift nil; see DESIGN 2.3).
@objc(UndefinedObject) public final class STUndefinedObject: NSObject {}
@objc(STTranscript) public final class STTranscript: NSObject {}
@objc(STSmalltalk) public final class STSmalltalk: NSObject {}

/// Receiver kinds used to select a primitive table.
enum Kind: Int {
    case nilKind, boolean, number, string, symbol, block, array, dictionary, set, klass, structValue
    case error, ref, pointer, association, cfunction, objcBlock, sys, transcript, smalltalk, context
    case exceptionSet, object
}

@inline(__always) func kindOf(_ o: AnyObject?) -> Kind {
    guard let o = o else { return .nilKind }
    if o === stTrue || o === stFalse { return .boolean }
    if object_isClass(o) { return .klass }
    if o is NSNumber { return .number }
    if o is NSString { return .string }
    if o is STSymbol { return .symbol }
    if o is STBlock { return .block }
    if o is NSArray { return .array }
    if o is NSDictionary { return .dictionary }
    if o is NSSet { return .set }
    if o is NSValue { return .structValue }
    if o is STError { return .error }
    if o is STRef { return .ref }
    if o is STPointer { return .pointer }
    if o is STAssociation { return .association }
    if o is STCFunction { return .cfunction }
    if o is STSys { return .sys }
    if o is STTranscript { return .transcript }
    if o is STSmalltalk { return .smalltalk }
    if o is STContextRef { return .context }
    if o is STExceptionSet { return .exceptionSet }
    if st_is_block(Unmanaged.passUnretained(o).toOpaque()) { return .objcBlock }
    return .object
}

// MARK: numbers

enum Num {
    case int(Int64)
    case dbl(Double)
    var double: Double {
        switch self { case .int(let i): return Double(i); case .dbl(let d): return d }
    }
}

@inline(__always) func numValue(_ o: AnyObject?) -> Num? {
    guard let n = o as? NSNumber, !isBoolean(n) else { return nil }
    if CFNumberIsFloatType(n) { return .dbl(n.doubleValue) }
    let i = n.int64Value
    // Unsigned 64-bit values above Int64.max become doubles.
    if i < 0, n.objCType.pointee == CChar(UInt8(ascii: "Q")) { return .dbl(Double(n.uint64Value)) }
    return .int(i)
}

@inline(__always) func makeNum(_ n: Num) -> AnyObject {
    switch n { case .int(let i): return NSNumber(value: i); case .dbl(let d): return NSNumber(value: d) }
}
@inline(__always) func makeInt(_ i: Int64) -> AnyObject { NSNumber(value: i) }
@inline(__always) func makeInt(_ i: Int) -> AnyObject { NSNumber(value: Int64(i)) }
@inline(__always) func makeDouble(_ d: Double) -> AnyObject { NSNumber(value: d) }

/// Integer value of a non-boolean NSNumber holding an integer (or integral double).
func intValue(_ o: AnyObject?) -> Int64? {
    switch numValue(o) {
    case .int(let i): return i
    case .dbl(let d): return (d.rounded() == d && abs(d) < 9.2e18) ? Int64(d) : nil
    case nil: return nil
    }
}

// MARK: collections (NSNull <-> nil at the Smalltalk boundary)

@inline(__always) func fromCollection(_ o: Any?) -> AnyObject? {
    guard let o = o else { return nil }
    let obj = o as AnyObject
    return obj is NSNull ? nil : obj
}
@inline(__always) func toCollection(_ o: AnyObject?) -> AnyObject { o ?? NSNull() }

@inline(__always) func arrayCount(_ a: NSArray) -> Int { CFArrayGetCount(a as CFArray) }
@inline(__always) func arrayAt(_ a: NSArray, _ i: Int) -> AnyObject? {
    guard let p = CFArrayGetValueAtIndex(a as CFArray, i) else { return nil }
    let o = Unmanaged<AnyObject>.fromOpaque(p).takeUnretainedValue()
    return o is NSNull ? nil : o
}

// MARK: geometry values (NSValue with CG struct encodings)

func pointValue(_ x: Double, _ y: Double) -> NSValue {
    var p = CGPoint(x: x, y: y)
    return NSValue(bytes: &p, objCType: "{CGPoint=dd}")
}
func sizeValue(_ w: Double, _ h: Double) -> NSValue {
    var s = CGSize(width: w, height: h)
    return NSValue(bytes: &s, objCType: "{CGSize=dd}")
}
func rectValue(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> NSValue {
    var r = CGRect(x: x, y: y, width: w, height: h)
    return NSValue(bytes: &r, objCType: "{CGRect={CGPoint=dd}{CGSize=dd}}")
}

/// Copies the bytes of an NSValue into a new buffer (caller deallocates). The size comes from
/// NSGetSizeAndAlignment so that -getValue:size: can never raise.
func nsValueBytes(_ v: NSValue) -> (buffer: UnsafeMutableRawPointer, size: Int) {
    var size = 0, align = 0
    NSGetSizeAndAlignment(v.objCType, &size, &align)
    let buf = UnsafeMutableRawPointer.allocate(byteCount: max(size, 16), alignment: 16)
    buf.initializeMemory(as: UInt8.self, repeating: 0, count: max(size, 16))
    if size > 0 { v.getValue(buf, size: size) }
    return (buf, size)
}
