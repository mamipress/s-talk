import AppKit
import STalkCore
import STalkUI

/// Duplicate, paste and tabs.
extension BuilderDocument {
    /// Copies of nodes (fresh ids) next to the originals, offset by 10 points. Answers the copies.
    @discardableResult
    public func duplicate(_ nodes: [STUINode]) -> [STUINode] {
        let originals = nodes.filter { n in !n.isRoot && !nodes.contains { o in o !== n && n.isDescendant(of: o) } }
        guard !originals.isEmpty else { return [] }
        var copies: [STUINode] = []
        perform("Duplicate", .structure) {
            var taken = doc.allIDs
            for n in originals {
                guard let parent = n.parent else { continue }
                let c = copy(n, taken: &taken)
                if let f = c.frame { c.frame = f.offsetBy(dx: 10, dy: 10) }
                // In a stack view (and a tab view) the order is the position: right after the original.
                let ordered = { () -> Bool in
                    guard let comp = STUIRegistry.shared.component(parent.kind) else { return false }
                    switch comp.container { case .stack, .tabs: return true; default: return false }
                }()
                if ordered, let i = parent.children.firstIndex(where: { $0 === n }) { parent.children.insert(c, at: i + 1) } else { parent.children.append(c) }
                copies.append(c)
            }
            var done: [STUINode] = []
            for p in copies.compactMap({ $0.parent }) where !done.contains(where: { $0 === p }) {
                normalizePins(in: p)
                done.append(p)
            }
        }
        return copies
    }

    /// Inserts copies of JSON nodes into `parent` (paste). Kinds the parent does not accept are skipped.
    /// The copies keep their arrangement; `step` (1, 2, … for repeated pastes) offsets them by 10 points each, and
    /// a group that would not be visible inside the parent's content area is moved to its top-left corner.
    @discardableResult
    public func paste(_ json: [JSONValue], into parent: STUINode, step: Int = 1) -> [STUINode] {
        var ids = Set<String>()
        let comp = STUIRegistry.shared.component(parent.kind)
        let nodes = json.compactMap { try? STUINode.from($0, path: "pasteboard", ids: &ids) }.filter { comp?.accepts(child: $0.kind) ?? false }
        guard !nodes.isEmpty else { return [] }
        var copies: [STUINode] = []
        perform("Paste", .structure) {
            var taken = doc.allIDs
            var renamed: [String: String] = [:]
            copies = nodes.map { copy($0, taken: &taken, renamed: &renamed) }
            // Pins among the pasted nodes follow their new ids.
            for c in copies {
                guard var p = c.pins else { continue }
                for e in STUIPins.Edge.allCases { if let id = p[e]?.to, let new = renamed[id] { p[e]?.to = new } }
                c.pins = p
            }
            let framed = copies.filter { $0.frame != nil }
            if let first = framed.first?.frame {
                let box = framed.dropFirst().reduce(first) { $0.union($1.frame!) }
                var d = CGPoint(x: CGFloat(10 * step), y: CGFloat(10 * step))
                if let s = size(of: parent) {
                    let moved = box.offsetBy(dx: d.x, dy: d.y)
                    let visible = CGRect(origin: .zero, size: s)
                    if !visible.contains(moved) {
                        let inset = CGFloat(20 + 10 * (step - 1))
                        d = CGPoint(x: min(inset, max(0, s.width - box.width)) - box.minX, y: min(inset, max(0, s.height - box.height)) - box.minY)
                    }
                }
                for c in framed { c.frame = c.frame!.offsetBy(dx: d.x, dy: d.y) }
            }
            parent.children.append(contentsOf: copies)
            normalizePins(in: parent)
        }
        return copies
    }

    private func copy(_ n: STUINode, taken: inout Set<String>) -> STUINode {
        var renamed: [String: String] = [:]
        return copy(n, taken: &taken, renamed: &renamed)
    }

    /// A deep copy with unique ids; `renamed` collects old id → new id.
    private func copy(_ n: STUINode, taken: inout Set<String>, renamed: inout [String: String]) -> STUINode {
        let c = n.copy(renamingAgainst: &taken)
        for (a, b) in zip(n.allNodes, c.allNodes) where a.id != b.id { renamed[a.id] = b.id }
        return c
    }

    // MARK: tabs

    /// Adds a tab ("Tab N") to a TabView, after `after` or at the end.
    @discardableResult
    public func addTab(to tabView: STUINode, after: STUINode? = nil) -> STUINode? {
        guard tabView.kind == "TabView" else { return nil }
        let n = makeNode("Tab", frame: nil)
        var number = tabView.children.count + 1
        while tabView.children.contains(where: { $0.props["title"]?.string == "Tab \(number)" }) { number += 1 }
        n.props["title"] = .string("Tab \(number)")
        perform("Add Tab", .structure) {
            let i = after.flatMap { a in tabView.children.firstIndex { $0 === a } }.map { $0 + 1 } ?? tabView.children.count
            tabView.children.insert(n, at: i)
        }
        return n
    }

    /// Moves a node among its siblings by `offset` positions (tab order, stack order, front-to-back order).
    public func moveChild(_ node: STUINode, by offset: Int, name: String = "Reorder") {
        guard let p = node.parent, let i = p.children.firstIndex(where: { $0 === node }) else { return }
        let j = min(max(i + offset, 0), p.children.count - 1)
        guard j != i else { return }
        perform(name, .structure) {
            p.children.remove(at: i)
            p.children.insert(node, at: j)
        }
    }
}
