import AppKit
import STalkUI

/// Pins (`props.pins`) in the builder. The frame is what the user sees and edits; the distances stored in the
/// pins are kept in step with it after every change of geometry or structure.
extension BuilderDocument {
    var rootSize: CGSize {
        let s = root.props["size"]?.numbers ?? [480, 320]
        return s.count == 2 ? CGSize(width: s[0], height: s[1]) : CGSize(width: 480, height: 320)
    }

    func size(of parent: STUINode) -> CGSize? { parent.isRoot ? rootSize : contentSize?(parent) }

    /// Makes the pins of `parent`'s children describe their frames: distances are recomputed, pins to nodes that
    /// are no longer siblings become pins to the parent.
    func normalizePins(in parent: STUINode, size: CGSize? = nil) {
        guard parent.children.contains(where: { $0.props["pins"] != nil }) else { return }
        let content = size ?? self.size(of: parent)
        for c in parent.children {
            guard var p = c.pins else { continue }
            func sibling(_ id: String) -> CGRect? { id == c.id ? nil : parent.children.first { $0.id == id }?.frame }
            if let s = content, let f = c.frame {
                p.refit(frame: f, parent: s, sibling: sibling)
            } else {
                for e in STUIPins.Edge.allCases { if let id = p[e]?.to, sibling(id) == nil { p[e] = nil } }
            }
            c.pins = p
        }
    }

    /// A container was resized by `delta`: its content area (or that of its tabs) changed by the same amount.
    func contentResized(_ node: STUINode, by delta: CGSize) {
        guard let comp = STUIRegistry.shared.component(node.kind) else { return }
        func grown(_ n: STUINode) -> CGSize? { contentSize?(n).map { CGSize(width: $0.width + delta.width, height: $0.height + delta.height) } }
        switch comp.container {
        case .views where node.kind != "ScrollView": normalizePins(in: node, size: grown(node))
        case .tabs: for tab in node.children { normalizePins(in: tab, size: grown(tab)) }
        default: break
        }
    }

    public enum PinFit {
        /// The node moves to where the pins put it (a distance was typed).
        case resolve
        /// The node stays; the distances are measured from its frame (a pin was switched on).
        case refit
    }

    /// Sets or removes (`nil`: back to anchors) the pins of a node.
    public func setPins(_ node: STUINode, _ pins: STUIPins?, fit: PinFit, name: String = "Change Pins") {
        guard let parent = node.parent else { return }
        perform(name, .frames([node])) {
            guard var p = pins else {
                if let old = node.pins { node.anchors = old.anchors }
                node.pins = nil
                return
            }
            func sibling(_ id: String) -> CGRect? { id == node.id ? nil : parent.children.first { $0.id == id }?.frame }
            if let s = size(of: parent), let f = node.frame {
                if fit == .resolve { node.frame = p.resolve(frame: f, parent: s, sibling: sibling) }
                if let f2 = node.frame { p.refit(frame: f2, parent: s, sibling: sibling) }
            }
            node.pins = p
            node.props["anchors"] = nil
            normalizePins(in: parent)
        }
    }

    /// Switches a node from anchors to pins that behave the same.
    public func enablePins(_ node: STUINode) {
        guard node.pins == nil, let parent = node.parent, let s = size(of: parent), let f = node.frame else { return }
        setPins(node, STUIPins(anchors: node.anchors, frame: f, parent: s), fit: .refit, name: "Use Pins")
    }
}
