import AppKit
import STalkCore
import STalkUI

/// The edited `.stui` document: the single source of truth of the builder. Every mutation goes through `perform`,
/// which records an undo step (a snapshot of the document text) and tells the window what changed.
@MainActor
public final class BuilderDocument {
    public enum Change {
        /// Children were added, removed or moved: rebuild the canvas.
        case structure
        /// A property of one node changed (applied to its live view).
        case property(STUINode, String)
        /// Frames or anchors of nodes changed.
        case frames([STUINode])
        /// Identity, connections or the owner changed (nothing to redraw).
        case identity(STUINode?)
        /// The whole document was replaced (undo/redo).
        case document
    }

    public private(set) var doc: STUIDocument
    public var path: String?
    public let undoManager = UndoManager()
    /// Called after each change (the window updates the canvas, outline and inspector).
    public var onChange: ((Change) -> Void)?
    private var savedText: String
    /// Live size of a container's content area (set by the window; pins are kept in step with frames through it).
    public var contentSize: ((STUINode) -> CGSize?)?

    public init(_ doc: STUIDocument, path: String?) {
        self.doc = doc
        self.path = path
        savedText = path == nil ? "" : doc.text
        undoManager.groupsByEvent = false
    }

    public var isDirty: Bool { doc.text != savedText }
    public var text: String { doc.text }
    public var root: STUINode { doc.root }

    public func markSaved() { savedText = doc.text }

    /// Runs a mutation as one undoable step named `name`. No-op mutations record nothing.
    public func perform(_ name: String, _ change: Change, _ body: () -> Void) {
        let before = doc.text
        body()
        guard doc.text != before else { return }
        undoManager.beginUndoGrouping()
        registerUndo(name, restoring: before)
        undoManager.endUndoGrouping()
        onChange?(change)
    }

    private func registerUndo(_ name: String, restoring text: String) {
        undoManager.registerUndo(withTarget: self) { d in
            MainActor.assumeIsolated { d.restore(text, name) }
        }
        undoManager.setActionName(name)
    }

    private func restore(_ text: String, _ name: String) {
        let current = doc.text
        guard let restored = try? STUIDocument.parse(text) else { return }
        doc = restored
        registerUndo(name, restoring: current)
        onChange?(.document)
    }

    // MARK: mutations

    /// A new node of `kind` with a unique id (and its initial children, e.g. the tabs of a TabView).
    public func makeNode(_ kind: String, frame: CGRect?) -> STUINode {
        var taken = doc.allIDs
        let n = STUINode(kind: kind, id: STUINode.uniqueID(base: kind, taken: taken))
        taken.insert(n.id)
        n.frame = frame
        if let comp = STUIRegistry.shared.component(kind) {
            n.children = comp.initialChildren().map { c in
                c.id = STUINode.uniqueID(base: c.id, taken: taken)
                taken.insert(c.id)
                return c
            }
        }
        return n
    }

    @discardableResult
    public func add(_ kind: String, to parent: STUINode, frame: CGRect?, index: Int? = nil) -> STUINode {
        let n = makeNode(kind, frame: frame)
        perform("Add \(STUIRegistry.shared.component(kind)?.displayName ?? kind)", .structure) {
            parent.children.insert(n, at: min(index ?? parent.children.count, parent.children.count))
        }
        return n
    }

    public func delete(_ nodes: [STUINode], name: String = "Delete") {
        let victims = nodes.filter { n in !n.isRoot && !nodes.contains(where: { o in o !== n && n.isDescendant(of: o) }) }
        guard !victims.isEmpty else { return }
        perform(victims.count == 1 && name == "Delete" ? "Delete \(victims[0].id)" : name, .structure) {
            let parents = victims.compactMap { $0.parent }
            for v in victims { v.parent?.children.removeAll { $0 === v } }
            for p in parents { normalizePins(in: p) }
        }
    }

    public func setFrames(_ changes: [(STUINode, CGRect)], name: String = "Move") {
        perform(name, .frames(changes.map { $0.0 })) {
            var resized: [(STUINode, CGSize)] = []
            for (n, r) in changes {
                if n.isRoot { n.props["size"] = .numbers([r.width.rounded(), r.height.rounded()]); continue }
                var f = r
                if let p = n.pins { f.size = p.clamped(f.size) }
                if let old = n.frame, old.size != f.size { resized.append((n, CGSize(width: f.width - old.width, height: f.height - old.height))) }
                n.frame = f
            }
            for (n, _) in changes {
                if n.isRoot { normalizePins(in: n, size: rootSize) } else if let p = n.parent { normalizePins(in: p) }
            }
            for (n, delta) in resized { contentResized(n, by: delta) }
        }
    }

    public func setAnchors(_ node: STUINode, _ anchors: Set<STUIAnchor>) {
        perform("Change Anchors", .frames([node])) { node.anchors = anchors }
    }

    /// Sets a property; a value equal to the default (or nil) removes it from the document.
    public func setProperty(_ node: STUINode, _ name: String, _ value: JSONValue?) {
        let comp = STUIRegistry.shared.component(node.kind)
        let prop = comp?.property(name)
        perform("Change \(prop?.label ?? name)", .property(node, name)) {
            if let v = value, !(prop?.isDefault(v) ?? false) {
                var stored = v
                if let p = prop, case .font = p.type { stored = STUIFont.normalized(v) }
                node.props[name] = stored
            } else {
                node.props[name] = nil
            }
            // Children pinned to the content area keep their frames; their distances follow.
            if node.isRoot && name == "size" { normalizePins(in: node, size: rootSize) }
            if node.kind == "ScrollView" && name == "contentSize", let n = node.props[name]?.numbers ?? prop?.defaultValue.numbers, n.count == 2 {
                normalizePins(in: node, size: CGSize(width: n[0], height: n[1]))
            }
        }
    }

    public func setID(_ node: STUINode, _ id: String) {
        let clean = id.filter { $0.isLetter || $0.isNumber || $0 == "_" }
        guard !clean.isEmpty, clean != node.id, doc.node(withID: clean) == nil else { return }
        perform("Rename", .identity(node)) {
            let old = node.id
            node.id = clean
            // Pins of siblings that refer to the node follow the new name.
            for s in node.parent?.children ?? [] {
                guard var p = s.pins, p.references.contains(old) else { continue }
                for e in STUIPins.Edge.allCases where p[e]?.to == old { p[e]?.to = clean }
                s.pins = p
            }
        }
    }

    public func setOutlet(_ node: STUINode, _ outlet: String?) {
        perform("Change Outlet", .identity(node)) { node.outlet = outlet?.isEmpty == true ? nil : outlet }
    }

    /// Sets the selector of the primary action (`event == "action"`) or of another event.
    public func setHandler(_ node: STUINode, event: String, _ selector: String?) {
        let sel = selector?.trimmingCharacters(in: .whitespaces)
        perform("Change Handler", .identity(node)) {
            let v = sel?.isEmpty == true ? nil : sel
            if event == "action" { node.action = v } else { node.events[event] = v }
        }
    }

    public func setOwner(_ owner: String?) {
        perform("Change Owner", .identity(nil)) { doc.owner = owner?.isEmpty == true ? nil : owner }
    }

    /// Moves nodes to another parent (or position among siblings); frames are given in the new parent's space.
    public func reparent(_ moves: [(node: STUINode, frame: CGRect?)], to parent: STUINode, index: Int? = nil) {
        let valid = moves.filter { !$0.node.isRoot && $0.node !== parent && !parent.isDescendant(of: $0.node) }
        guard !valid.isEmpty else { return }
        perform(valid.count == 1 ? "Move \(valid[0].node.id)" : "Move", .structure) {
            var at = min(index ?? parent.children.count, parent.children.count)
            var olds: [STUINode] = []
            for m in valid {
                if let old = m.node.parent, let i = old.children.firstIndex(where: { $0 === m.node }) {
                    old.children.remove(at: i)
                    if old === parent && i < at { at -= 1 }
                    if old !== parent { olds.append(old) }
                }
                if let f = m.frame { m.node.frame = f }
                parent.children.insert(m.node, at: at)
                at += 1
            }
            for p in olds + [parent] { normalizePins(in: p) }
        }
    }

}
