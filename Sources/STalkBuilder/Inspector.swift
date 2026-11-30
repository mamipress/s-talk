import AppKit
import STalkCore
import STalkUI

/// The inspector: Identity, Layout, Properties and Events of the selection, generated from the component descriptor.
/// Edits go through the uiDocument (undoable) and apply to the live view immediately.
@MainActor
final class InspectorView: NSView {
    weak var controller: BuilderWindowController?
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    /// Editor controls by name (property names, `id`, `outlet`, `owner`, `x`…`height`, `anchor.left`…, `event.<name>`).
    var controls: [String: NSView] = [:]
    var refreshers: [() -> Void] = []
    var retained: [AnyObject] = []
    private(set) var shownNodes: [STUINode] = []
    /// Whether the pin editors were built for the shown node (they appear and disappear with `props.pins`).
    var pinsShown = false
    /// True when the editors no longer match the node (pins switched on or off, e.g. by undo): rebuild.
    var isStale: Bool { shownNodes.count == 1 && pinsShown != (shownNodes[0].props["pins"] != nil) }

    final class Flipped: NSView { override var isFlipped: Bool { true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 10, left: 10, bottom: 16, right: 10)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let doc = Flipped()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)
        scroll.documentView = doc
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        addSubview(scroll)
        NSLayoutConstraint.activate([
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func control(_ name: String) -> NSView? { controls[name] }

    // MARK: building

    func show(_ nodes: [STUINode]) {
        for v in stack.arrangedSubviews { stack.removeArrangedSubview(v); v.removeFromSuperview() }
        controls = [:]; refreshers = []; retained = []; pinsShown = false
        shownNodes = nodes
        guard let c = controller else { return }
        if nodes.count > 1 {
            header("\(nodes.count) Items Selected")
            note("Move, nudge, duplicate or delete them together; select one item to edit its properties.")
            arrangeSection(nodes)
            return
        }
        let node = nodes.first ?? c.uiDocument.root
        shownNodes = [node]
        let comp = STUIRegistry.shared.component(node.kind)
        identity(node, comp)
        layout(node, comp)
        if node.kind == "TabView" { tabsSection(node) } else if node.kind == "Tab", let tv = node.parent { tabsSection(tv) }
        if let comp = comp { properties(node, comp); events(node, comp) } else {
            header("Properties")
            note("Unknown kind '\(node.kind)': its provider is not registered. The node is shown as a placeholder and saved unchanged.")
            let raw = NSTextField(wrappingLabelWithString: JSONWriter.write(.object(node.props)))
            raw.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
            raw.textColor = .secondaryLabelColor
            add(raw)
        }
    }

    /// Updates the values shown (after an edit, a drag or undo) without rebuilding the editors.
    func refreshValues() { for r in refreshers { r() } }

    func add(_ v: NSView) {
        stack.addArrangedSubview(v)
        v.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -20).isActive = true
    }

    func header(_ title: String) {
        let l = NSTextField(labelWithString: title)
        l.font = .systemFont(ofSize: 12, weight: .bold)
        let box = NSBox()
        box.boxType = .separator
        if !stack.arrangedSubviews.isEmpty {
            add(box)
            box.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
        }
        add(l)
    }

    func note(_ s: String) {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        add(l)
        l.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
    }

    func labelled(_ title: String, _ editor: NSView) {
        let l = NSTextField(labelWithString: title)
        l.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        l.textColor = .secondaryLabelColor
        l.alignment = .right
        l.lineBreakMode = .byTruncatingTail
        l.widthAnchor.constraint(equalToConstant: 92).isActive = true
        let row = EditorFactory.row([l, editor], spacing: 6)
        row.alignment = editor is NSScrollView ? .top : .centerY
        add(row)
        row.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -20).isActive = true
    }

    func field(_ name: String, _ value: String, placeholder: String = "", width: CGFloat? = nil, refresh: @escaping () -> String,
                       commit: @escaping (String) -> Void) -> NSTextField {
        let f = EditorFactory.textField(value, width: width, retain: &retained, commit: commit)
        f.placeholderString = placeholder
        controls[name] = f
        refreshers.append { [weak f] in if let f = f, f.currentEditor() == nil { f.stringValue = refresh() } }
        return f
    }

    // MARK: sections

    private func identity(_ node: STUINode, _ comp: STUIComponent?) {
        guard let c = controller else { return }
        let d = c.uiDocument
        header("Identity")
        let kind = NSTextField(labelWithString: (comp?.displayName ?? node.kind) + "  (\(node.kind)" + (comp.map { $0.provider == AppKitProvider.providerName ? "" : ", " + $0.provider } ?? ", unknown") + ")")
        kind.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        labelled("Kind", kind)
        labelled("ID", field("id", node.id, refresh: { node.id }) { d.setID(node, $0) })
        if node.isRoot {
            labelled("Owner Class", field("owner", d.doc.owner ?? "", placeholder: c.defaultOwner, refresh: { d.doc.owner ?? "" }) { d.setOwner($0) })
        }
        if comp?.canBeOutlet ?? true {
            labelled("Outlet", field("outlet", node.outlet ?? "", placeholder: "none (e.g. \(node.id))", refresh: { node.outlet ?? "" }) { d.setOutlet(node, $0) })
        }
        for p in comp?.properties ?? [] where p.identity {
            propertyRow(node, p)
        }
    }

    private func layout(_ node: STUINode, _ comp: STUIComponent?) {
        guard let c = controller else { return }
        let d = c.uiDocument
        header("Layout")
        if node.isRoot {
            if let p = comp?.property("size") { propertyRow(node, p) }
            return
        }
        if node.kind == "Tab" { note("A tab fills its tab view."); return }
        let inStack = c.isInStack(node)
        func frame() -> CGRect { node.frame ?? CGRect(origin: .zero, size: comp?.defaultSize ?? CGSize(width: 100, height: 20)) }
        func setter(_ key: WritableKeyPath<CGRect, CGFloat>) -> (String) -> Void {
            { s in
                guard let v = Double(s.trimmingCharacters(in: .whitespaces)) else { NSSound.beep(); return }
                var f = frame()
                f[keyPath: key] = CGFloat(v)
                if f.width < 1 || f.height < 1 { NSSound.beep(); return }
                d.setFrames([(node, f)], name: "Change Frame")
            }
        }
        let fx = field("x", EditorFactory.number(frame().minX), width: 52, refresh: { EditorFactory.number(frame().minX) }, commit: setter(\.origin.x))
        let fy = field("y", EditorFactory.number(frame().minY), width: 52, refresh: { EditorFactory.number(frame().minY) }, commit: setter(\.origin.y))
        let fw = field("width", EditorFactory.number(frame().width), width: 52, refresh: { EditorFactory.number(frame().width) }, commit: setter(\.size.width))
        let fh = field("height", EditorFactory.number(frame().height), width: 52, refresh: { EditorFactory.number(frame().height) }, commit: setter(\.size.height))
        fx.isEnabled = !inStack; fy.isEnabled = !inStack
        labelled("Position", EditorFactory.row([small("x"), fx, small("y"), fy, NSView()]))
        labelled("Size", EditorFactory.row([small("w"), fw, small("h"), fh, NSView()]))
        if inStack { note("Arranged by its stack view: only the size applies."); return }
        var buttons: [NSView] = []
        for a in STUIAnchor.allCases {
            let t = ClosureTarget { s in
                guard let b = s as? NSButton else { return }
                var set = node.anchors
                if b.state == .on { set.insert(a) } else { set.remove(a) }
                d.setAnchors(node, set)
            }
            retained.append(t)
            let b = NSButton(title: a.rawValue.capitalized, target: t, action: #selector(ClosureTarget.fire(_:)))
            b.setButtonType(.pushOnPushOff)
            b.bezelStyle = .push
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            b.state = node.anchors.contains(a) ? .on : .off
            b.toolTip = "Pin the \(a.rawValue) edge to the parent (both edges of an axis: the size follows the parent)"
            controls["anchor." + a.rawValue] = b
            refreshers.append { [weak b] in b?.state = node.anchors.contains(a) ? .on : .off }
            buttons.append(b)
        }
        let grid = EditorFactory.row(buttons, spacing: 2)
        labelled("Anchors", grid)
        pinsSection(node, anchorButtons: buttons)
    }

    func small(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = .systemFont(ofSize: 10)
        l.textColor = .tertiaryLabelColor
        return l
    }

    private func properties(_ node: STUINode, _ comp: STUIComponent) {
        let props = comp.properties.filter { !$0.identity && !(node.isRoot && $0.name == "size") }
        guard !props.isEmpty else { return }
        header("Properties")
        for p in props { propertyRow(node, p) }
    }

    private func propertyRow(_ node: STUINode, _ p: STUIProperty) {
        guard let d = controller?.uiDocument else { return }
        let current = { node.props[p.name].flatMap { p.type.accepts($0) ? $0 : nil } ?? p.defaultValue }
        let ed = EditorFactory.editor(for: p, value: current(), retain: &retained) { v in d.setProperty(node, p.name, v) }
        for (k, v) in ed.controls { controls[k] = v }
        let refresh = ed.refresh
        let probe = ed.controls.values.first
        refreshers.append {
            // Do not overwrite a field that is being edited.
            if let f = probe as? NSTextField, f.currentEditor() != nil { return }
            refresh(current())
        }
        labelled(p.label, ed.view)
    }

    private func events(_ node: STUINode, _ comp: STUIComponent) {
        guard let c = controller else { return }
        let d = c.uiDocument
        let evs = comp.allEvents
        header("Events")
        if evs.isEmpty { note("This component sends no events."); return }
        for ev in evs {
            let current = { ev.name == "action" ? (node.action ?? "") : (node.events[ev.name] ?? "") }
            let f = field("event." + ev.name, current(), placeholder: OwnerSource.defaultSelector(id: node.id, event: ev.name), refresh: current) {
                d.setHandler(node, event: ev.name, $0)
            }
            f.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            let t = ClosureTarget { [weak c] _ in c?.editHandler(node, event: ev.name) }
            retained.append(t)
            let b = NSButton(title: "Edit Handler", target: t, action: #selector(ClosureTarget.fire(_:)))
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            b.bezelStyle = .push
            controls["handler." + ev.name] = b
            labelled(ev.label, EditorFactory.row([f, b]))
        }
    }
}
