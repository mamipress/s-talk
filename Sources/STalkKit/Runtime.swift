import Foundation
import STShim

/// Class introspection through STShim with raw class pointers: never sends messages
/// (enumerating classes must not run +initialize on them).
enum Runtime {
    typealias ClassRef = UnsafeMutableRawPointer

    /// Parses (and frees) a newline/tab record string from the shim.
    private static func records(_ p: UnsafeMutablePointer<CChar>) -> [[String]] {
        defer { free(p) }
        let s = String(cString: p)
        return s.split(separator: "\n").map { $0.split(separator: "\t", omittingEmptySubsequences: false).map(String.init) }
    }

    static func allClasses() -> [ClassRef] {
        var n: UInt32 = 0
        guard let list = st_copy_class_list(&n) else { return [] }
        defer { free(UnsafeMutableRawPointer(list)) }
        var out: [ClassRef] = []
        out.reserveCapacity(Int(n))
        for i in 0..<Int(n) { if let c = list[i] { out.append(c) } }
        return out
    }

    static func name(_ c: ClassRef) -> String { String(cString: st_class_name(c)) }
    static func image(_ c: ClassRef) -> String? { st_class_image(c).map { String(cString: $0) } }
    static func superclass(_ c: ClassRef) -> ClassRef? { st_class_superclass(c) }
    static func metaclass(_ c: ClassRef) -> ClassRef? { st_class_metaclass(c) }

    static func superclassChain(_ c: ClassRef) -> [ClassRef] {
        var out: [ClassRef] = []
        var k: ClassRef? = c
        while let x = k, out.count < 64 { out.append(x); k = superclass(x) }
        return out
    }

    static func methods(_ c: ClassRef) -> [(selector: String, types: String)] {
        records(st_class_methods(c)).compactMap { $0.count >= 2 ? ($0[0], $0[1]) : nil }
    }
    static func properties(_ c: ClassRef) -> [(name: String, attributes: String)] {
        records(st_class_properties(c)).compactMap { $0.count >= 2 ? ($0[0], $0[1]) : nil }
    }
    static func protocols(_ c: ClassRef) -> [String] {
        records(st_class_protocols(c)).compactMap { $0.first }
    }
    static func ivars(_ c: ClassRef) -> [(name: String, types: String, offset: Int)] {
        records(st_class_ivars(c)).compactMap { $0.count >= 3 ? ($0[0], $0[1], Int($0[2]) ?? 0) : nil }
    }

    static func ref(_ cls: AnyClass) -> ClassRef { Unmanaged.passUnretained(cls as AnyObject).toOpaque() }

    /// Framework / library name for an image path ("/System/.../AppKit.framework/.../AppKit" -> "AppKit").
    static func imageDisplayName(_ path: String?) -> String {
        guard let p = path, !p.isEmpty else { return "(unknown image)" }
        let comps = p.split(separator: "/")
        if let fw = comps.last(where: { $0.hasSuffix(".framework") }) { return String(fw.dropLast(10)) }
        var last = String(comps.last ?? Substring(p))
        if last.hasSuffix(".dylib") { last = String(last.dropLast(6)) }
        return last
    }
}
