import Foundation
import STalkCore

/// One row of the inspector outline: a value (with lazily computed children) or a group of rows.
/// A value row knows where its value comes from (`source`), so it can be read again and, where there is a
/// well-defined way, written.
@MainActor
public final class InspectorNode {
    public let name: String
    public let isGroup: Bool
    public private(set) var value: AnyObject?
    /// Original Swift value, for Mirror-based children of structs, enums and Swift objects.
    private(set) var raw: Any?
    /// Shown instead of the printString (errors, raw pointers, unreadable values).
    public private(set) var displayOverride: String?
    /// Where the value was read from (owner and accessor).
    private(set) var source: InspectorSource
    private var loader: (() -> [InspectorNode])?
    private var loaded: [InspectorNode]?
    private var cachedText: String?
    /// Element count of a collection when its children were built.
    private var shape: Int?
    /// Set when a refresh gave this row a new owner or value while its children were loaded.
    var stale = false

    init(name: String, value: AnyObject?, raw: Any? = nil, display: String? = nil, source: InspectorSource = .fixed) {
        self.name = name; isGroup = false; self.value = value; self.raw = raw; displayOverride = display; loader = nil
        self.source = source
    }

    init(name: String, source: InspectorSource) {
        self.name = name; isGroup = false; self.source = source; loader = nil
        let r = source.read()
        value = r.value; raw = r.raw; displayOverride = r.display
    }

    init(group: String, _ loader: @escaping () -> [InspectorNode]) {
        name = group; isGroup = true; value = nil; raw = nil; displayOverride = nil; self.loader = loader; source = .fixed
    }

    /// Text of the value column (cached until the row is read again).
    public var valueText: String {
        if isGroup { return "" }
        if let d = displayOverride { return d }
        if let t = cachedText { return t }
        let t = SafeDisplay.text(value)
        cachedText = t
        return t
    }

    /// The value text if it has been computed (rows that were never displayed have none).
    var shownText: String? { isGroup ? "" : displayOverride ?? cachedText }

    /// Class column: the Swift type for Mirror rows, otherwise the public class (private cluster classes skipped).
    public var classText: String {
        if isGroup || value == nil && (displayOverride != nil || raw == nil) { return "" }
        if let r = raw, !(type(of: r) is AnyClass) { return String(describing: type(of: r)) }
        guard let o = value else { return "" }
        if o === stTrue || o === stFalse { return "Boolean" }
        if object_isClass(o) { return SafeDisplay.className(o) }
        return object_getClass(o).map(displayClassName) ?? "?"
    }

    /// The exact runtime class (tooltip).
    public var realClassText: String { isGroup ? "" : SafeDisplay.className(value) }

    public var isExpandable: Bool {
        if isGroup { return true }
        if displayOverride != nil && value == nil { return false }
        return InspectorChildren.mayHaveChildren(value, raw: raw)
    }

    /// Children, computed on first access.
    public var children: [InspectorNode] {
        if let c = loaded { return c }
        let c = build()
        loaded = c
        shape = InspectorChildren.elementCount(value)
        return c
    }

    // Building rows reads properties and reflects on the object (Mirror may send -class): never a debugger pause.
    private func build() -> [InspectorNode] {
        STalk.shared.interpreter.withoutDebugger { loader?() ?? InspectorChildren.children(of: value, raw: raw) }
    }

    /// Child with the given name (selftests).
    public func child(named n: String) -> InspectorNode? { children.first { $0.name == n } }
    public func child(prefixed p: String) -> InspectorNode? { children.first { $0.name.hasPrefix(p) } }

    // MARK: refreshing

    var isLoaded: Bool { loaded != nil }
    var loadedChildren: [InspectorNode] { loaded ?? [] }

    /// Takes a newly read value. True when it is a different object (or a different placeholder).
    @discardableResult
    func apply(_ r: InspectorReading) -> Bool {
        let same = r.value === value && r.display == displayOverride
        value = r.value; raw = r.raw; displayOverride = r.display
        cachedText = nil
        return !same
    }

    /// True when the children were built for a collection that has since grown or shrunk.
    var shapeChanged: Bool { loaded != nil && shape != InspectorChildren.elementCount(value) }

    func unload() { loaded = nil; shape = nil }

    /// Builds the children again, keeping the row objects whose names still match (so the outline keeps their
    /// expansion and selection). Kept rows take the new owner and value and are marked stale when those changed.
    func rebuildChildren() {
        guard let old = loaded else { return }
        var byName: [String: InspectorNode] = [:]
        for o in old where byName[o.name] == nil { byName[o.name] = o }
        loaded = build().map { fresh in
            guard let kept = byName[fresh.name], kept.isGroup == fresh.isGroup else { return fresh }
            byName[fresh.name] = nil
            kept.adopt(fresh)
            return kept
        }
        shape = InspectorChildren.elementCount(value)
    }

    private func adopt(_ fresh: InspectorNode) {
        source = fresh.source
        loader = fresh.loader
        if isGroup { stale = true; return }
        if apply(InspectorReading(value: fresh.value, raw: fresh.raw, display: fresh.displayOverride)) { stale = true }
    }
}

/// Hook for Smalltalk-defined slots (Stage 3 class definitions keep instance variables in a slot dictionary).
@MainActor
public enum InspectorHooks {
    public static var slots: ((AnyObject) -> [(String, AnyObject?)])?
}
