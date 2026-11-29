import AppKit

/// `.stui` frames have a top-left origin in the parent's space; AppKit views (unless flipped) have a bottom-left one.
public enum STUILayout {
    /// AppKit frame in `parent` for a top-left `frame`.
    public static func appKitFrame(_ r: CGRect, in parent: NSView) -> CGRect {
        parent.isFlipped ? r : CGRect(x: r.minX, y: parent.bounds.height - r.maxY, width: r.width, height: r.height)
    }

    /// Top-left frame of an AppKit frame in `parent` (inverse of `appKitFrame`).
    public static func designFrame(_ r: CGRect, in parent: NSView) -> CGRect { appKitFrame(r, in: parent) }

    /// Autoresizing mask for pinned edges: an edge that is not pinned has a flexible margin; pinning both edges
    /// of an axis makes the size flexible instead.
    public static func mask(_ a: Set<STUIAnchor>, flipped: Bool) -> NSView.AutoresizingMask {
        var m: NSView.AutoresizingMask = []
        switch (a.contains(.left), a.contains(.right)) {
        case (true, true): m.insert(.width)
        case (true, false): m.insert(.maxXMargin)
        case (false, true): m.insert(.minXMargin)
        case (false, false): m.formUnion([.minXMargin, .maxXMargin])
        }
        // In a non-flipped parent the top margin is the max-Y margin.
        let topMargin: NSView.AutoresizingMask = flipped ? .minYMargin : .maxYMargin
        let bottomMargin: NSView.AutoresizingMask = flipped ? .maxYMargin : .minYMargin
        switch (a.contains(.top), a.contains(.bottom)) {
        case (true, true): m.insert(.height)
        case (true, false): m.insert(bottomMargin)
        case (false, true): m.insert(topMargin)
        case (false, false): m.formUnion([.minYMargin, .maxYMargin])
        }
        return m
    }
}

/// Makes the live view tree of a document (used by the runtime loader and by the builder's canvas).
@MainActor
public final class STUIBuild {
    public let context: STUIApplyContext
    public private(set) var warnings: [String] = []
    /// Every node that got a view, in tree order.
    public private(set) var pairs: [(node: STUINode, view: NSView)] = []
    private var byNode: [ObjectIdentifier: NSView] = [:]
    /// Size constraints of stack children (their priorities depend on the distribution; see StackLayout.swift).
    var stackSizes: [ObjectIdentifier: (width: NSLayoutConstraint, height: NSLayoutConstraint)] = [:]

    public init(context: STUIApplyContext) { self.context = context }

    public func view(for node: STUINode) -> NSView? { byNode[ObjectIdentifier(node)] }

    func warn(_ s: String) { warnings.append(s) }

    static func describe(_ n: STUINode) -> String { "\(n.kind) '\(n.id)'" }

    /// Builds the root (a Window node) and all descendants. The answer is an STUIRootView.
    public func buildRoot(_ root: STUINode) throws -> STUIRootView {
        guard root.kind == "Window" else { throw STUIError("the root node must be a Window, not \(root.kind)") }
        guard let v = makeView(root) as? STUIRootView else { throw STUIError("the Window component did not make a root view") }
        buildChildren(of: root, in: v)
        return v
    }

    /// Creates the view of one node: size, then properties (validated; defaults for absent ones). Unknown kinds
    /// and failed creations give a placeholder view.
    public func makeView(_ node: STUINode) -> NSView {
        let view: NSView
        guard let comp = STUIRegistry.shared.component(node.kind) else {
            warn("unknown kind '\(node.kind)' (node '\(node.id)'): shown as a placeholder, preserved when saved")
            view = STUIPlaceholderView(message: "unknown kind \(node.kind)")
            view.setFrameSize(node.frame?.size ?? CGSize(width: 120, height: 40))
            record(node, view)
            return view
        }
        view = comp.make(node.props, context)
        if let ph = view as? STUIPlaceholderView { warn("\(STUIBuild.describe(node)): \(ph.message)") }
        if let f = node.props["frame"], !(f.numbers?.count == 4) { warn("\(STUIBuild.describe(node)): frame must be [x, y, width, height], got \(f.brief) (ignored)") }
        if let a = node.props["anchors"] {
            if a.strings == nil || a.strings!.contains(where: { STUIAnchor(rawValue: $0) == nil }) {
                warn("\(STUIBuild.describe(node)): anchors must be a list of left/top/right/bottom, got \(a.brief)")
            }
        }
        if let p = node.props["pins"] {
            var problems: [String] = []
            _ = STUIPins(json: p, problems: &problems)
            for m in problems { warn("\(STUIBuild.describe(node)): \(m) (ignored)") }
        }
        view.setFrameSize(node.frame?.size ?? comp.defaultSize)
        let placeholder = view is STUIPlaceholderView
        for (k, v) in node.props.sorted(by: { $0.key < $1.key }) where k != "frame" && k != "anchors" && k != "pins" {
            guard let p = comp.property(k) else { warn("\(STUIBuild.describe(node)): unknown property '\(k)' (kept, not applied)"); continue }
            if !p.type.accepts(v) { warn("\(STUIBuild.describe(node)): property '\(k)' must be \(p.type.expectation), got \(v.brief) (ignored)") }
        }
        if !placeholder {
            for p in comp.properties where !p.atCreation {
                let stored = node.props[p.name].flatMap { p.type.accepts($0) ? $0 : nil }
                p.apply(view, stored ?? p.defaultValue, context)
            }
        }
        record(node, view)
        return view
    }

    private func record(_ node: STUINode, _ view: NSView) {
        pairs.append((node, view))
        byNode[ObjectIdentifier(node)] = view
    }

    /// Builds and places the children of a container node.
    public func buildChildren(of node: STUINode, in view: NSView) {
        guard let comp = STUIRegistry.shared.component(node.kind), comp.isContainer, !(view is STUIPlaceholderView) else { return }
        let content = comp.contentView(view)
        for child in node.children {
            if !comp.accepts(child: child.kind), STUIRegistry.shared.component(child.kind) != nil {
                warn("\(STUIBuild.describe(child)) cannot be a child of \(STUIBuild.describe(node)) (skipped, preserved when saved)")
                continue
            }
            let cv = makeView(child)
            place(cv, child, in: content, of: comp, containerView: view)
            buildChildren(of: child, in: cv)
        }
        switch comp.container {
        case .stack: finishStack(node, view)
        case .views: applyPins(of: node, in: content)
        default: break
        }
    }

    /// Places a child view in its parent according to the container kind.
    public func place(_ v: NSView, _ node: STUINode, in content: NSView, of comp: STUIComponent, containerView: NSView) {
        switch comp.container {
        case .stack:
            guard let stack = containerView as? NSStackView else { return }
            v.translatesAutoresizingMaskIntoConstraints = false
            let size = node.frame?.size ?? v.frame.size
            let w = v.widthAnchor.constraint(equalToConstant: size.width), h = v.heightAnchor.constraint(equalToConstant: size.height)
            w.priority = .defaultHigh; h.priority = .defaultHigh
            NSLayoutConstraint.activate([w, h])
            stackSizes[ObjectIdentifier(v)] = (w, h)
            stack.addArrangedSubview(v)
        case .tabs:
            guard let tabs = containerView as? NSTabView else { return }
            let item = NSTabViewItem(identifier: node.id)
            item.label = (v as? STUITabContentView)?.title ?? node.id
            item.view = v
            (v as? STUITabContentView)?.item = item
            tabs.addTabViewItem(item)
            v.frame = tabs.contentRect
            v.autoresizingMask = [.width, .height]
        case .views, .none:
            let f = node.frame ?? CGRect(origin: CGPoint(x: 20, y: 20), size: v.frame.size)
            v.frame = STUILayout.appKitFrame(f, in: content)
            v.autoresizingMask = STUILayout.mask(node.anchors, flipped: content.isFlipped)
            content.addSubview(v)
        }
    }
}
