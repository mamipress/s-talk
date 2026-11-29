import AppKit
import STalkUI

/// Edit-menu actions (the overlay is the first responder of the canvas) and the context menu.
extension OverlayView {
    @objc func copy(_ sender: Any?) { controller?.copySelection() }
    @objc func cut(_ sender: Any?) { controller?.cutSelection() }
    @objc func paste(_ sender: Any?) { controller?.pasteNodes() }
    @objc override func selectAll(_ sender: Any?) { controller?.selectAllSiblings() }

    /// Right-click: selects the component under the pointer (unless it is already selected) and offers the
    /// editing commands that apply.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let c = controller else { return nil }
        let p = convert(event.locationInWindow, from: nil)
        if let n = node(at: p) {
            let hit = n.kind == "TabView" ? (tabNode(of: n, at: p) ?? n) : n
            if !c.selection.contains(where: { $0 === hit }) { c.select([hit]) }
        }
        return contextMenu()
    }

    func contextMenu() -> NSMenu? {
        guard let c = controller else { return nil }
        let m = NSMenu(title: "Canvas")
        m.autoenablesItems = false
        func add(_ title: String, _ target: AnyObject, _ action: Selector, enabled: Bool = true, id: String? = nil) {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
            i.target = target
            i.isEnabled = enabled
            if let id = id { i.identifier = NSUserInterfaceItemIdentifier(id) }
            m.addItem(i)
        }
        let some = c.selection.contains { !$0.isRoot }
        add("Cut", self, #selector(cut(_:)), enabled: some)
        add("Copy", self, #selector(copy(_:)), enabled: some)
        add("Paste", self, #selector(paste(_:)), enabled: BuilderWindowController.pasteboardNodes() != nil)
        add("Duplicate", c, #selector(BuilderWindowController.duplicate(_:)), enabled: some)
        add("Delete", c, #selector(BuilderWindowController.delete(_:)), enabled: some)
        if let ctx = c.tabContext {
            let i = ctx.tab.flatMap { t in ctx.tabView.children.firstIndex { $0 === t } }
            m.addItem(.separator())
            add("Add Tab", c, #selector(BuilderWindowController.addTabAction(_:)))
            add("Delete Tab", c, #selector(BuilderWindowController.removeTabAction(_:)), enabled: ctx.tab != nil)
            add("Move Tab Left", c, #selector(BuilderWindowController.moveTabLeftAction(_:)), enabled: (i ?? 0) > 0)
            add("Move Tab Right", c, #selector(BuilderWindowController.moveTabRightAction(_:)), enabled: i.map { $0 < ctx.tabView.children.count - 1 } ?? false)
        }
        if c.selection.count > 1 {
            m.addItem(.separator())
            for cmd in ArrangeCommand.allCases {
                add(cmd.title, c, #selector(BuilderWindowController.arrangeAction(_:)), enabled: c.canArrange(cmd), id: cmd.rawValue)
            }
        }
        return m
    }
}
