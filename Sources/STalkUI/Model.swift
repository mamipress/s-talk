import Foundation
import STalkCore

/// Error reading a `.stui` document (with a position for JSON syntax errors).
public struct STUIError: Error, CustomStringConvertible {
    public let message: String
    public var line: Int? = nil
    public var column: Int? = nil
    public init(_ message: String, line: Int? = nil, column: Int? = nil) { self.message = message; self.line = line; self.column = column }
    public var description: String { message }
}

/// Edge of the parent a view is pinned to (`anchors`).
public enum STUIAnchor: String, CaseIterable {
    case left, top, right, bottom
}

/// One node of a `.stui` document: a component with its properties, children and connections.
/// `frame` and `anchors` live in `props` like every other property (see STAGE4-NOTES for the format).
public final class STUINode {
    public var kind: String
    public var id: String
    /// Properties that differ from the component's defaults (plus unknown ones, preserved for round trips).
    public var props: [String: JSONValue]
    public var children: [STUINode] { didSet { for c in children { c.parent = self } } }
    public var outlet: String?
    /// Owner selector of the component's primary action.
    public var action: String?
    /// Owner selectors of other events the component declares (event name → selector).
    public var events: [String: String]
    /// Node-level keys this version does not know (kept as they were).
    public var extra: [String: JSONValue]
    public internal(set) weak var parent: STUINode?

    public init(kind: String, id: String, props: [String: JSONValue] = [:], children: [STUINode] = [], outlet: String? = nil,
                action: String? = nil, events: [String: String] = [:], extra: [String: JSONValue] = [:]) {
        self.kind = kind; self.id = id; self.props = props; self.children = children
        self.outlet = outlet; self.action = action; self.events = events; self.extra = extra
        for c in children { c.parent = self }
    }

    static let knownKeys: Set<String> = ["kind", "id", "props", "children", "outlet", "action", "events"]

    // MARK: JSON

    public var json: JSONValue {
        var o = extra
        o["kind"] = .string(kind)
        o["id"] = .string(id)
        if !props.isEmpty { o["props"] = .object(props) }
        if !children.isEmpty { o["children"] = .array(children.map { $0.json }) }
        if let x = outlet, !x.isEmpty { o["outlet"] = .string(x) }
        if let x = action, !x.isEmpty { o["action"] = .string(x) }
        if !events.isEmpty { o["events"] = .object(events.mapValues { .string($0) }) }
        return .object(o)
    }

    /// Reads a node; `path` names it in error messages (e.g. `root.children[2]`).
    public static func from(_ v: JSONValue, path: String, ids: inout Set<String>) throws -> STUINode {
        guard let o = v.object else { throw STUIError("\(path) must be an object, not \(v.brief)") }
        guard let kind = o["kind"]?.string, !kind.isEmpty else { throw STUIError("\(path) has no \"kind\"") }
        var id = o["id"]?.string ?? ""
        if id.isEmpty || ids.contains(id) { id = uniqueID(base: kind, taken: ids) }
        ids.insert(id)
        var props: [String: JSONValue] = [:]
        if let p = o["props"] {
            guard let po = p.object else { throw STUIError("\(path).props must be an object") }
            props = po
        }
        var children: [STUINode] = []
        if let c = o["children"] {
            guard let ca = c.array else { throw STUIError("\(path).children must be an array") }
            for (i, cv) in ca.enumerated() { children.append(try from(cv, path: "\(path).children[\(i)]", ids: &ids)) }
        }
        var events: [String: String] = [:]
        if let e = o["events"] {
            guard let eo = e.object else { throw STUIError("\(path).events must be an object") }
            for (k, v) in eo {
                guard let s = v.string else { throw STUIError("\(path).events.\(k) must be a selector string") }
                events[k] = s
            }
        }
        func str(_ k: String) throws -> String? {
            guard let v = o[k], !v.isNull else { return nil }
            guard let s = v.string else { throw STUIError("\(path).\(k) must be a string") }
            return s.isEmpty ? nil : s
        }
        let extra = o.filter { !knownKeys.contains($0.key) }
        return STUINode(kind: kind, id: id, props: props, children: children, outlet: try str("outlet"), action: try str("action"),
                        events: events, extra: extra)
    }

    /// A deep copy (new identity) with fresh ids where they collide with `taken`. Renamed copies lose their
    /// outlet and connections (two views cannot share an outlet; handlers are named after ids).
    public func copy(renamingAgainst taken: inout Set<String>) -> STUINode {
        let renamed = taken.contains(id)
        let newID = renamed ? STUINode.uniqueID(base: kind, taken: taken) : id
        taken.insert(newID)
        return STUINode(kind: kind, id: newID, props: props, children: children.map { $0.copy(renamingAgainst: &taken) },
                        outlet: renamed ? nil : outlet, action: renamed ? nil : action, events: renamed ? [:] : events, extra: extra)
    }

    // MARK: geometry

    /// `frame` as a rect with a top-left origin in the parent's coordinate space, or nil.
    public var frame: CGRect? {
        get {
            guard let n = props["frame"]?.numbers, n.count == 4 else { return nil }
            return CGRect(x: n[0], y: n[1], width: n[2], height: n[3])
        }
        set {
            if let r = newValue { props["frame"] = .numbers([r.minX, r.minY, r.width, r.height].map { ($0 * 2).rounded() / 2 }) } else { props["frame"] = nil }
        }
    }

    /// Pinned edges; `["left", "top"]` when absent. Unknown names are ignored.
    public var anchors: Set<STUIAnchor> {
        get {
            guard let a = props["anchors"]?.strings else { return [.left, .top] }
            return Set(a.compactMap { STUIAnchor(rawValue: $0) })
        }
        set {
            if newValue == [.left, .top] { props["anchors"] = nil; return }
            props["anchors"] = .strings(STUIAnchor.allCases.filter { newValue.contains($0) }.map { $0.rawValue })
        }
    }

    // MARK: tree

    /// This node and all descendants, depth first (parents before children).
    public var allNodes: [STUINode] { [self] + children.flatMap { $0.allNodes } }

    public func node(withID id: String) -> STUINode? { allNodes.first { $0.id == id } }

    public var isRoot: Bool { parent == nil }

    /// Index path from the root (empty for the root).
    public var indexPath: [Int] {
        guard let p = parent, let i = p.children.firstIndex(where: { $0 === self }) else { return [] }
        return p.indexPath + [i]
    }

    public func isDescendant(of other: STUINode) -> Bool {
        var p = parent
        while let x = p { if x === other { return true }; p = x.parent }
        return false
    }

    /// `button`, `button2`, … (first letter lowercased) not in `taken`.
    public static func uniqueID(base kind: String, taken: Set<String>) -> String {
        let b = kind.prefix(1).lowercased() + kind.dropFirst()
        if !taken.contains(b) { return b }
        var n = 2
        while taken.contains("\(b)\(n)") { n += 1 }
        return "\(b)\(n)"
    }
}

/// A `.stui` document: format version, owner class name and the root (Window) node.
public final class STUIDocument: Equatable {
    public static let currentFormat = 1
    public var owner: String?
    public var root: STUINode
    /// Top-level keys this version does not know (kept as they were).
    public var extra: [String: JSONValue]

    public init(owner: String? = nil, root: STUINode, extra: [String: JSONValue] = [:]) {
        self.owner = owner; self.root = root; self.extra = extra
    }

    /// A new document with an empty window.
    public static func empty(title: String = "Window") -> STUIDocument {
        STUIDocument(root: STUINode(kind: "Window", id: "window", props: ["title": .string(title)]))
    }

    public var json: JSONValue {
        var o = extra
        o["format"] = .number(Double(STUIDocument.currentFormat))
        if let x = owner, !x.isEmpty { o["owner"] = .string(x) }
        o["root"] = root.json
        return .object(o)
    }

    /// The file text (pretty-printed, sorted keys, trailing newline).
    public var text: String { JSONWriter.write(json) }

    public static func parse(_ text: String) throws -> STUIDocument {
        let v: JSONValue
        do { v = try JSONParser.parse(text) } catch let e as JSONParseError {
            throw STUIError("malformed JSON at line \(e.line), column \(e.column): \(e.message)", line: e.line, column: e.column)
        }
        guard let o = v.object else { throw STUIError("a .stui document must be a JSON object") }
        guard let f = o["format"] else { throw STUIError("missing \"format\" (expected \(currentFormat))") }
        guard let n = f.number, n == Double(currentFormat) else {
            throw STUIError("unsupported format \(f.brief) (this version reads format \(currentFormat))")
        }
        var owner: String? = nil
        if let ov = o["owner"], !ov.isNull {
            guard let s = ov.string else { throw STUIError("\"owner\" must be a class name string") }
            owner = s.isEmpty ? nil : s
        }
        guard let r = o["root"] else { throw STUIError("missing \"root\"") }
        var ids = Set<String>()
        let root = try STUINode.from(r, path: "root", ids: &ids)
        return STUIDocument(owner: owner, root: root, extra: o.filter { !["format", "owner", "root"].contains($0.key) })
    }

    public static func load(path: String) throws -> STUIDocument {
        let text: String
        do { text = try String(contentsOfFile: path, encoding: .utf8) } catch {
            throw STUIError("cannot read \(path): \(error.localizedDescription)")
        }
        do { return try parse(text) } catch let e as STUIError {
            throw STUIError("\((path as NSString).lastPathComponent): \(e.message)", line: e.line, column: e.column)
        }
    }

    public func save(path: String) throws {
        try text.write(toFile: path, atomically: true, encoding: .utf8)
    }

    public func node(withID id: String) -> STUINode? { root.node(withID: id) }
    public var allIDs: Set<String> { Set(root.allNodes.map { $0.id }) }

    public static func == (a: STUIDocument, b: STUIDocument) -> Bool { a.json == b.json }

    public func copy() -> STUIDocument { (try? STUIDocument.parse(text)) ?? STUIDocument.empty() }
}
