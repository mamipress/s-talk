import Foundation

/// Names for completion and quick help taken from the ObjC runtime: all class names, and the selectors of the
/// classes of public frameworks with the classes that implement them. Built off the main thread with
/// message-free runtime calls (like `ClassCatalog`); read on the main thread.
final class CompletionIndex: @unchecked Sendable {
    static let shared = CompletionIndex()

    struct Implementor {
        let cls: Runtime.ClassRef
        let isClassMethod: Bool
    }

    /// (lowercased name, name), sorted by the lowercased name. Names starting with "_" are left out.
    private var classNames: [(key: String, name: String)] = []
    private var selectorsByKey: [(key: String, name: String)] = []
    /// Unique selectors sorted by name, with the range of `impl` for each.
    private var selectors: [String] = []
    private var implStart: [Int32] = []
    /// Index into `implClasses`, shifted left by one; the low bit marks a class method.
    private var impl: [Int32] = []
    private var implClasses: [Runtime.ClassRef] = []

    private(set) var isLoaded = false
    private var loading = false
    private var loadedClassCount = 0
    private var waiters: [() -> Void] = []

    /// Starts loading if needed (again when many classes were added since, e.g. a framework was loaded).
    /// `done` is called on the main queue when a load finishes; not called if nothing is loading.
    func ensureLoaded(_ done: (() -> Void)? = nil) {
        let count = Int(objc_getClassList(nil, 0))
        if isLoaded && count - loadedClassCount < 50 { return }
        if let d = done { waiters.append(d) }
        if loading { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let built = CompletionIndex.build()
            DispatchQueue.main.async {
                self.classNames = built.classNames
                self.selectorsByKey = built.selectorsByKey
                self.selectors = built.selectors
                self.implStart = built.implStart
                self.impl = built.impl
                self.implClasses = built.implClasses
                self.loadedClassCount = built.classCount
                self.isLoaded = true
                self.loading = false
                let w = self.waiters
                self.waiters = []
                for f in w { f() }
            }
        }
    }

    private struct Built {
        var classNames: [(key: String, name: String)] = []
        var selectorsByKey: [(key: String, name: String)] = []
        var selectors: [String] = []
        var implStart: [Int32] = []
        var impl: [Int32] = []
        var implClasses: [Runtime.ClassRef] = []
        var classCount = 0
    }

    /// Classes whose selectors are offered when the receiver is unknown: public system frameworks and libobjc.
    private static func isPublic(image: String?) -> Bool {
        guard let p = image else { return false }
        return p.hasPrefix("/System/Library/Frameworks/") || p.hasPrefix("/usr/lib/")
    }

    private static func build() -> Built {
        var b = Built()
        let classes = Runtime.allClasses()
        b.classCount = classes.count
        var publicImage: [String: Bool] = [:]
        var pairs: [(sel: String, impl: Int32)] = []
        for c in classes {
            let name = Runtime.name(c)
            if name.hasPrefix("_") || name.contains(".") || name.contains("$") { continue }
            b.classNames.append((name.lowercased(), name))
            let image = Runtime.image(c)
            let pub: Bool
            if let i = image, let known = publicImage[i] { pub = known } else { pub = isPublic(image: image); if let i = image { publicImage[i] = pub } }
            guard pub else { continue }
            let id = Int32(b.implClasses.count)
            b.implClasses.append(c)
            for m in Runtime.methods(c) where !m.selector.hasPrefix("_") && !m.selector.hasPrefix(".") { pairs.append((m.selector, id << 1)) }
            if let meta = Runtime.metaclass(c) {
                for m in Runtime.methods(meta) where !m.selector.hasPrefix("_") && !m.selector.hasPrefix(".") { pairs.append((m.selector, id << 1 | 1)) }
            }
        }
        b.classNames.sort { $0.key < $1.key }
        pairs.sort { $0.sel < $1.sel }
        var i = 0
        while i < pairs.count {
            let s = pairs[i].sel
            b.selectors.append(s)
            b.implStart.append(Int32(b.impl.count))
            while i < pairs.count && pairs[i].sel == s { b.impl.append(pairs[i].impl); i += 1 }
        }
        b.implStart.append(Int32(b.impl.count))
        b.selectorsByKey = b.selectors.map { ($0.lowercased(), $0) }
        b.selectorsByKey.sort { $0.key < $1.key }
        return b
    }

    private static func prefixed(_ list: [(key: String, name: String)], _ prefix: String, limit: Int) -> [String] {
        let p = prefix.lowercased()
        var lo = 0, hi = list.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if list[mid].key < p { lo = mid + 1 } else { hi = mid }
        }
        var out: [String] = []
        while lo < list.count, out.count < limit, list[lo].key.hasPrefix(p) { out.append(list[lo].name); lo += 1 }
        return out
    }

    /// Class names starting with the prefix (case-insensitive).
    func classNames(prefix: String, limit: Int) -> [String] { CompletionIndex.prefixed(classNames, prefix, limit: limit) }

    /// Selectors of public framework classes starting with the prefix (case-insensitive).
    func selectors(prefix: String, limit: Int) -> [String] { CompletionIndex.prefixed(selectorsByKey, prefix, limit: limit) }

    /// Public framework classes that implement the selector themselves.
    func implementors(of selector: String) -> [Implementor] {
        var lo = 0, hi = selectors.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if selectors[mid] < selector { lo = mid + 1 } else { hi = mid }
        }
        guard lo < selectors.count, selectors[lo] == selector else { return [] }
        return (Int(implStart[lo])..<Int(implStart[lo + 1])).map {
            Implementor(cls: implClasses[Int(impl[$0] >> 1)], isClassMethod: impl[$0] & 1 == 1)
        }
    }

    var selectorCount: Int { selectors.count }
    var classCount: Int { classNames.count }
}
