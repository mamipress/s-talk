import AppKit
import STalkUI

extension NSPasteboard.PasteboardType {
    /// A component kind dragged from the palette.
    static let stuiKind = NSPasteboard.PasteboardType("com.mamipress.s-talk.stui.kind")
    /// Copied nodes (a JSON array of nodes).
    static let stuiNodes = NSPasteboard.PasteboardType("com.mamipress.s-talk.stui.nodes")
    /// A node dragged in the hierarchy outline (its id).
    static let stuiNodeID = NSPasteboard.PasteboardType("com.mamipress.s-talk.stui.node-id")
}

/// Transparent view above the live views. In design mode it receives every mouse and key event (the live controls
/// never see them): selection, moving, resizing, nudging, deleting, dropping palette items. It draws selection
/// handles, container outlines, snapping guides and drop targets.
@MainActor
final class OverlayView: NSView {
    enum Handle: CaseIterable { case nw, n, ne, e, se, s, sw, w }
    struct Item { let node: STUINode; let start: CGRect; let rect: NSRect }
    enum Drag {
        case none
        case move(origin: NSPoint, items: [Item], primary: STUINode, moved: Bool)
        case resize(handle: Handle, node: STUINode, start: CGRect, rect: NSRect, origin: NSPoint)
        /// Rubber band over the children of `container`; `base` is the selection it adds to (Shift).
        case marquee(origin: NSPoint, container: STUINode, base: [STUINode], moved: Bool)
    }

    weak var canvas: CanvasView!
    weak var controller: BuilderWindowController?
    private(set) var drag: Drag = .none
    /// Snapping guides (overlay coordinates) shown while dragging.
    private(set) var guideLines: [Snapper.Guide] = []
    private(set) var dropTarget: STUINode?
    /// The rubber band being dragged (overlay coordinates).
    private(set) var marqueeRect: NSRect?
    /// One screen point in canvas units: lines, handles and thresholds keep their size on screen when zoomed.
    var unit: CGFloat { 1 / max(canvas?.zoom ?? 1, 0.01) }
    private var preview: [ObjectIdentifier: NSRect] = [:]
    private var pendingFrames: [(STUINode, CGRect)] = []

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Every point inside belongs to the overlay: the live controls below never get mouse events.
    override func hitTest(_ point: NSPoint) -> NSView? { frame.contains(point) ? self : nil }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.stuiKind])
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var doc: BuilderDocument? { controller?.uiDocument }
    private var selection: [STUINode] { controller?.selection ?? [] }

    // MARK: geometry

    func rect(_ n: STUINode) -> NSRect? { preview[ObjectIdentifier(n)] ?? canvas.rect(of: n) }

    /// The deepest node under a point (the root when nothing else is there).
    func node(at p: NSPoint) -> STUINode? {
        guard let root = doc?.root else { return nil }
        func visit(_ n: STUINode) -> STUINode? {
            guard let r = canvas.rect(of: n), r.contains(p) else { return nil }
            if !(canvas.view(for: n) is STUIPlaceholderView) {
                for c in n.children.reversed() { if let hit = visit(c) { return hit } }
            }
            return n
        }
        return visit(root) ?? root
    }

    /// The deepest container under a point that accepts `kind`, skipping the given nodes and their descendants.
    func container(at p: NSPoint, accepting kind: String?, excluding: [STUINode] = []) -> STUINode? {
        guard let root = doc?.root else { return nil }
        func excluded(_ n: STUINode) -> Bool { excluding.contains { n === $0 || n.isDescendant(of: $0) } }
        func visit(_ n: STUINode) -> STUINode? {
            guard !excluded(n), let r = canvas.rect(of: n), r.contains(p), !(canvas.view(for: n) is STUIPlaceholderView) else { return nil }
            for c in n.children.reversed() { if let hit = visit(c) { return hit } }
            guard let comp = STUIRegistry.shared.component(n.kind), comp.isContainer else { return nil }
            if let k = kind, !comp.accepts(child: k) { return nil }
            return n
        }
        return visit(root)
    }

    /// Container node of a point for a drop, falling back to the root.
    func dropContainer(at p: NSPoint, kind: String, excluding: [STUINode] = []) -> STUINode? {
        container(at: p, accepting: kind, excluding: excluding) ?? doc.flatMap { d in
            STUIRegistry.shared.component("Window")!.accepts(child: kind) ? d.root : nil
        }
    }

    /// Model frame of a node (for the root: its size at the origin).
    func modelFrame(_ n: STUINode) -> CGRect {
        if n.isRoot {
            let s = n.props["size"]?.numbers ?? [480, 320]
            return CGRect(x: 0, y: 0, width: s.count == 2 ? s[0] : 480, height: s.count == 2 ? s[1] : 320)
        }
        if let f = n.frame { return f }
        // No stored frame (e.g. stack children): derive it from the live view.
        if let r = canvas.rect(of: n), let p = n.parent, let c = canvas.contentRect(of: p) {
            return CGRect(x: r.minX - c.minX, y: r.minY - c.minY, width: r.width, height: r.height)
        }
        return .zero
    }

    func isInStack(_ n: STUINode) -> Bool {
        guard let p = n.parent, let comp = STUIRegistry.shared.component(p.kind) else { return false }
        if case .stack = comp.container { return true }
        return false
    }
    func isInTabs(_ n: STUINode) -> Bool { n.kind == "Tab" }

    func handleRects(_ r: NSRect) -> [(Handle, NSRect)] {
        let s: CGFloat = 7 * unit
        func at(_ x: CGFloat, _ y: CGFloat) -> NSRect { NSRect(x: x - s / 2, y: y - s / 2, width: s, height: s) }
        return [(.nw, at(r.minX, r.minY)), (.n, at(r.midX, r.minY)), (.ne, at(r.maxX, r.minY)), (.e, at(r.maxX, r.midY)),
                (.se, at(r.maxX, r.maxY)), (.s, at(r.midX, r.maxY)), (.sw, at(r.minX, r.maxY)), (.w, at(r.minX, r.midY))]
    }

    /// Handles offered for a node (the root and stack children resize only to the right and down).
    func handles(for n: STUINode) -> [Handle] {
        if isInTabs(n) { return [] }
        if n.isRoot || isInStack(n) { return [.e, .se, .s] }
        return Handle.allCases
    }

    func handle(at p: NSPoint) -> (Handle, STUINode)? {
        guard selection.count == 1, let n = selection.first, let r = rect(n) else { return nil }
        let allowed = handles(for: n)
        for (h, hr) in handleRects(r) where allowed.contains(h) && hr.insetBy(dx: -3 * unit, dy: -3 * unit).contains(p) { return (h, n) }
        return nil
    }

    private func snapper(for node: STUINode, excluding: [STUINode]) -> Snapper {
        guard let p = node.parent else { return Snapper(siblings: [], parentSize: .zero) }
        let sibs = p.children.filter { s in !excluding.contains { $0 === s } }.map { modelFrame($0) }
        let size = canvas.contentView(of: p)?.bounds.size ?? .zero
        return Snapper(siblings: sibs, parentSize: size, threshold: Snapper.threshold * unit)
    }

    private func overlayGuides(_ g: [Snapper.Guide], parent: STUINode?) -> [Snapper.Guide] {
        guard let p = parent, let c = canvas.contentRect(of: p) else { return [] }
        return g.map { if case .x(let x) = $0 { return .x(x + c.minX) } else if case .y(let y) = $0 { return .y(y + c.minY) }; return $0 }
    }

    // MARK: mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let p = convert(event.locationInWindow, from: nil)
        guard let c = controller else { return }
        if event.clickCount == 2, let n = node(at: p), !n.isRoot {
            c.select([n])
            c.editHandler(n)
            return
        }
        if let (h, n) = handle(at: p) {
            drag = .resize(handle: h, node: n, start: modelFrame(n), rect: rect(n) ?? .zero, origin: p)
            return
        }
        guard let n = node(at: p) else { return }
        let shift = event.modifierFlags.contains(.shift)
        // A click on a tab's label shows and selects that tab.
        if n.kind == "TabView", let tab = tabNode(of: n, at: p) {
            c.select([tab])
            drag = .none
            return
        }
        // Empty space of the window or of a tab (or anywhere with ⌘): a rubber band over that container's children.
        if n.isRoot || isInTabs(n) || event.modifierFlags.contains(.command) {
            let container = marqueeContainer(for: n)
            if !shift { c.select([n.isRoot || isInTabs(n) ? n : container]) }
            drag = .marquee(origin: p, container: container, base: shift ? selection.filter { !$0.isRoot } : [], moved: false)
            return
        }
        if shift {
            if n.isRoot { return }
            var sel = selection.filter { !$0.isRoot }
            if let i = sel.firstIndex(where: { $0 === n }) { sel.remove(at: i) } else { sel.append(n) }
            c.select(sel.isEmpty ? [n.parent ?? n] : sel)
            drag = .none
            return
        }
        if !selection.contains(where: { $0 === n }) { c.select([n]) }
        if n.isRoot || isInTabs(n) { drag = .none; return }
        let items = selection.filter { !$0.isRoot && !isInTabs($0) }.map { Item(node: $0, start: modelFrame($0), rect: canvas.rect(of: $0) ?? .zero) }
        drag = .move(origin: p, items: items, primary: n, moved: false)
    }

    override func mouseDragged(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        let snapping = !event.modifierFlags.contains(.option)
        switch drag {
        case .none:
            return
        case .move(let origin, let items, let primary, let moved):
            var dx = p.x - origin.x, dy = p.y - origin.y
            if !moved && hypot(dx, dy) < 3 * unit { return }
            drag = .move(origin: origin, items: items, primary: primary, moved: true)
            let target = container(at: p, accepting: primary.kind, excluding: items.map { $0.node })
            let reparenting = target != nil && target !== primary.parent && !(primary.parent?.isRoot == true && target == nil)
            dropTarget = (target != nil && target !== primary.parent) ? target : nil
            guideLines = []
            if snapping, !reparenting, !isInStack(primary), let pi = items.first(where: { $0.node === primary }) {
                let (snapped, g) = snapper(for: primary, excluding: items.map { $0.node }).snapMove(pi.start.offsetBy(dx: dx, dy: dy))
                dx = snapped.minX - pi.start.minX
                dy = snapped.minY - pi.start.minY
                guideLines = overlayGuides(g, parent: primary.parent)
            }
            pendingFrames = []
            for it in items {
                let r = it.rect.offsetBy(dx: dx, dy: dy)
                preview[ObjectIdentifier(it.node)] = r
                let f = it.start.offsetBy(dx: dx, dy: dy)
                pendingFrames.append((it.node, f))
                // Move the live view too (views placed by frames; stack children are shown by their outline only).
                if !isInStack(it.node), let v = canvas.view(for: it.node), let parent = it.node.parent, let content = canvas.contentView(of: parent) {
                    v.frame = STUILayout.appKitFrame(f, in: content)
                }
            }
            needsDisplay = true
        case .resize(let h, let n, let start, let r0, let origin):
            let dx = p.x - origin.x, dy = p.y - origin.y
            var f = start
            let left = [.nw, .w, .sw].contains(h), right = [.ne, .e, .se].contains(h)
            let top = [.nw, .n, .ne].contains(h), bottom = [.sw, .s, .se].contains(h)
            if left { f.origin.x += dx; f.size.width -= dx }
            if right { f.size.width += dx }
            if top { f.origin.y += dy; f.size.height -= dy }
            if bottom { f.size.height += dy }
            f = f.standardized
            guideLines = []
            if snapping && !n.isRoot {
                let (s, g) = snapper(for: n, excluding: [n]).snapResize(f, left: left, right: right, top: top, bottom: bottom)
                f = s
                guideLines = overlayGuides(g, parent: n.parent)
            } else if n.isRoot {
                f = CGRect(x: 0, y: 0, width: max(120, (f.width / 8).rounded() * 8), height: max(80, (f.height / 8).rounded() * 8))
            }
            f.size.width = max(f.width, 4); f.size.height = max(f.height, 4)
            pendingFrames = [(n, f)]
            preview[ObjectIdentifier(n)] = NSRect(x: r0.minX + (f.minX - start.minX), y: r0.minY + (f.minY - start.minY), width: f.width, height: f.height)
            if !n.isRoot && !isInStack(n), let v = canvas.view(for: n), let parent = n.parent, let content = canvas.contentView(of: parent) {
                v.frame = STUILayout.appKitFrame(f, in: content)
            }
            needsDisplay = true
        case .marquee(let origin, let container, let base, let moved):
            if !moved && hypot(p.x - origin.x, p.y - origin.y) < 3 * unit { return }
            drag = .marquee(origin: origin, container: container, base: base, moved: true)
            let r = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
            marqueeRect = r
            var sel = base
            for child in container.children where !sel.contains(where: { $0 === child }) {
                if let cr = canvas.rect(of: child), cr.intersects(r) { sel.append(child) }
            }
            if sel.isEmpty { sel = [container] }
            // Only when the set changes: selecting rebuilds the inspector.
            if sel.count != selection.count || !zip(sel, selection).allSatisfy({ $0 === $1 }) { controller?.select(sel) }
            needsDisplay = true
        }
    }

    /// The container whose children a rubber band started on `n` selects.
    func marqueeContainer(for n: STUINode) -> STUINode {
        if let comp = STUIRegistry.shared.component(n.kind), !(canvas.view(for: n) is STUIPlaceholderView) {
            switch comp.container {
            case .views, .stack: return n
            default: break
            }
        }
        return n.parent ?? n
    }

    /// The Tab node whose label is under a point of a TabView's tab strip.
    func tabNode(of tabView: STUINode, at p: NSPoint) -> STUINode? {
        guard let tv = canvas.view(for: tabView) as? NSTabView, let item = tv.tabViewItem(at: tv.convert(p, from: self)),
              let id = item.identifier as? String else { return nil }
        return tabView.children.first { $0.id == id }
    }

    override func mouseUp(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        defer {
            drag = .none; preview = [:]; guideLines = []; dropTarget = nil; pendingFrames = []; marqueeRect = nil
            needsDisplay = true
        }
        guard let c = controller, let d = doc else { return }
        switch drag {
        case .none, .marquee:
            return
        case .move(_, let items, let primary, let moved):
            guard moved else {
                // A plain click on a node of a multiple selection selects just that node.
                if selection.count > 1, !event.modifierFlags.contains(.shift) { c.select([primary]) }
                return
            }
            let target = container(at: p, accepting: primary.kind, excluding: items.map { $0.node })
            if let t = target, t !== primary.parent, let content = canvas.contentRect(of: t) {
                let moves = items.map { it -> (node: STUINode, frame: CGRect?) in
                    let r = preview[ObjectIdentifier(it.node)] ?? it.rect
                    let x = ((r.minX - content.minX) / Snapper.grid).rounded() * Snapper.grid
                    let y = ((r.minY - content.minY) / Snapper.grid).rounded() * Snapper.grid
                    return (it.node, CGRect(x: x, y: y, width: it.start.width, height: it.start.height))
                }
                d.reparent(moves, to: t, index: stackIndex(in: t, at: p))
            } else if isInStack(primary), let parent = primary.parent {
                d.reparent(items.map { ($0.node, nil) }, to: parent, index: stackIndex(in: parent, at: p))
            } else {
                d.setFrames(pendingFrames, name: "Move")
            }
            c.select(items.map { $0.node })
        case .resize(_, let n, let start, _, _):
            guard let f = pendingFrames.first?.1, f != start else { return }
            d.setFrames([(n, f)], name: "Resize")
        }
    }

    /// Insertion index among the arranged children of a stack for a point (nil for other containers).
    func stackIndex(in parent: STUINode, at p: NSPoint) -> Int? {
        guard let comp = STUIRegistry.shared.component(parent.kind), case .stack = comp.container,
              let stack = canvas.view(for: parent) as? NSStackView else { return nil }
        let vertical = stack.orientation == .vertical
        var i = 0
        for child in parent.children {
            guard let r = canvas.rect(of: child) else { i += 1; continue }
            if vertical ? p.y < r.midY : p.x < r.midX { return i }
            i += 1
        }
        return parent.children.count
    }

    // MARK: keys

    override func keyDown(with event: NSEvent) {
        guard let c = controller else { super.keyDown(with: event); return }
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        switch event.keyCode {
        case 123: c.nudge(dx: -step, dy: 0)
        case 124: c.nudge(dx: step, dy: 0)
        case 125: c.nudge(dx: 0, dy: step)
        case 126: c.nudge(dx: 0, dy: -step)
        case 51, 117: c.deleteSelection()
        case 53: c.select([])
        default: super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, let c = controller, event.modifierFlags.contains(.command) else { return super.performKeyEquivalent(with: event) }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard mods == .command else { return super.performKeyEquivalent(with: event) }
        switch event.charactersIgnoringModifiers {
        case "d": c.duplicateSelection(); return true
        case "c": c.copySelection(); return true
        case "x": c.cutSelection(); return true
        case "v": c.pasteNodes(); return true
        case "a": c.selectAllSiblings(); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    // MARK: palette drops

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let kind = sender.draggingPasteboard.string(forType: .stuiKind) else { return [] }
        dropTarget = dropContainer(at: convert(sender.draggingLocation, from: nil), kind: kind)
        needsDisplay = true
        return dropTarget == nil ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { dropTarget = nil; needsDisplay = true }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        defer { dropTarget = nil; needsDisplay = true }
        guard let kind = sender.draggingPasteboard.string(forType: .stuiKind), let c = controller else { return false }
        return c.addComponent(kind, at: convert(sender.draggingLocation, from: nil)) != nil
    }

    // MARK: drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let d = doc else { return }
        // Outlines of borderless containers so that they can be found and targeted.
        let u = unit
        let dashed = NSColor.secondaryLabelColor.withAlphaComponent(0.45)
        for n in d.root.allNodes where !n.isRoot && (n.kind == "View" || n.kind == "StackView") {
            guard let r = rect(n) else { continue }
            let path = NSBezierPath(rect: r.insetBy(dx: 0.5 * u, dy: 0.5 * u))
            path.setLineDash([3 * u, 3 * u], count: 2, phase: 0)
            dashed.setStroke()
            path.lineWidth = u
            path.stroke()
        }
        if let t = dropTarget, let r = canvas.contentRect(of: t) ?? rect(t) {
            NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
            r.fill()
            NSColor.controlAccentColor.setStroke()
            let path = NSBezierPath(rect: r.insetBy(dx: u, dy: u))
            path.lineWidth = 2 * u
            path.stroke()
        }
        let accent = NSColor.controlAccentColor
        for n in selection {
            guard let r = rect(n) else { continue }
            let path = NSBezierPath(rect: r.insetBy(dx: -u, dy: -u))
            path.lineWidth = 2 * u
            accent.setStroke()
            path.stroke()
            if selection.count == 1 {
                let allowed = handles(for: n)
                for (h, hr) in handleRects(r.insetBy(dx: -u, dy: -u)) where allowed.contains(h) {
                    NSColor.white.setFill()
                    hr.fill()
                    accent.setStroke()
                    let hp = NSBezierPath(rect: hr.insetBy(dx: 0.5 * u, dy: 0.5 * u))
                    hp.lineWidth = u
                    hp.stroke()
                }
            }
        }
        NSColor.systemPink.setStroke()
        for g in guideLines {
            let path = NSBezierPath()
            switch g {
            case .x(let x): path.move(to: NSPoint(x: x, y: bounds.minY)); path.line(to: NSPoint(x: x, y: bounds.maxY))
            case .y(let y): path.move(to: NSPoint(x: bounds.minX, y: y)); path.line(to: NSPoint(x: bounds.maxX, y: y))
            }
            path.lineWidth = u
            path.stroke()
        }
        if let m = marqueeRect {
            accent.withAlphaComponent(0.12).setFill()
            m.fill()
            accent.withAlphaComponent(0.8).setStroke()
            let path = NSBezierPath(rect: m.insetBy(dx: 0.5 * u, dy: 0.5 * u))
            path.lineWidth = u
            path.stroke()
        }
    }
}
