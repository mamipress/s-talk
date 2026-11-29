import AppKit
import STalkUI

/// Tabs of a TabView: which one the canvas shows, adding, removing, renaming and reordering.
extension BuilderWindowController {
    /// The Tab node shown on the canvas for a TabView node.
    public func shownTab(of tabView: STUINode) -> STUINode? {
        if let id = shownTabs[tabView.id], let t = tabView.children.first(where: { $0.id == id }) { return t }
        return tabView.children.first { $0.kind == "Tab" }
    }

    /// Shows a tab on the canvas without changing the selection.
    public func showTab(_ tab: STUINode) {
        guard tab.kind == "Tab", let tabs = tab.parent else { return }
        shownTabs[tabs.id] = tab.id
        applyShownTabs()
        canvas.overlay.needsDisplay = true
        inspector.refreshValues()
    }

    /// Re-selects the remembered tabs in the live tab views (they are recreated by every rebuild).
    func applyShownTabs() {
        for n in uiDocument.root.allNodes where n.kind == "TabView" {
            guard let tv = canvas.view(for: n) as? NSTabView, let shown = shownTab(of: n),
                  let item = tv.tabViewItems.first(where: { ($0.identifier as? String) == shown.id }) else { continue }
            if tv.selectedTabViewItem !== item { tv.selectTabViewItem(item) }
        }
        canvas.rootView?.layoutSubtreeIfNeeded()
    }

    /// The TabView the tab commands apply to: the selected TabView, or the one of the selected Tab.
    var tabContext: (tabView: STUINode, tab: STUINode?)? {
        guard selection.count == 1, let n = selection.first else { return nil }
        if n.kind == "TabView" { return (n, shownTab(of: n)) }
        if n.kind == "Tab", let p = n.parent { return (p, n) }
        return nil
    }

    @discardableResult
    public func addTab(to tabView: STUINode, after: STUINode? = nil) -> STUINode? {
        guard let t = uiDocument.addTab(to: tabView, after: after) else { NSSound.beep(); return nil }
        select([t])
        return t
    }

    public func removeTab(_ tab: STUINode) {
        guard tab.kind == "Tab", let tabs = tab.parent, let i = tabs.children.firstIndex(where: { $0 === tab }) else { return }
        uiDocument.delete([tab], name: "Delete Tab")
        let rest = tabs.children
        if rest.isEmpty { select([tabs]) } else { select([rest[min(i, rest.count - 1)]]) }
    }

    public func moveTab(_ tab: STUINode, by offset: Int) {
        guard tab.kind == "Tab" else { return }
        uiDocument.moveChild(tab, by: offset, name: "Reorder Tabs")
        select([tab])
    }

    public func renameTab(_ tab: STUINode, _ title: String) { uiDocument.setProperty(tab, "title", .string(title)) }

    @objc func addTabAction(_ sender: Any?) { if let c = tabContext { addTab(to: c.tabView, after: c.tab) } }
    @objc func removeTabAction(_ sender: Any?) { if let t = tabContext?.tab { removeTab(t) } }
    @objc func moveTabLeftAction(_ sender: Any?) { if let t = tabContext?.tab { moveTab(t, by: -1) } }
    @objc func moveTabRightAction(_ sender: Any?) { if let t = tabContext?.tab { moveTab(t, by: 1) } }
}
