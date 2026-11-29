import AppKit
import STalkUI

/// Inspector sections added in stage 5: arrange buttons (multiple selection), the tabs of a TabView, pins.
extension InspectorView {
    func iconButton(_ symbol: String, _ tip: String, name: String, _ body: @escaping () -> Void) -> NSButton {
        let t = ClosureTarget { _ in body() }
        retained.append(t)
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: tip) ?? NSImage(), target: t, action: #selector(ClosureTarget.fire(_:)))
        b.bezelStyle = .push
        b.controlSize = .small
        b.toolTip = tip
        controls[name] = b
        return b
    }

    // MARK: arrange

    func arrangeSection(_ nodes: [STUINode]) {
        guard let c = controller else { return }
        header("Arrange")
        func buttons(_ cmds: [ArrangeCommand]) -> NSView {
            EditorFactory.row(cmds.map { cmd in
                let b = iconButton(cmd.symbol, cmd.title, name: "arrange." + cmd.rawValue) { [weak c] in c?.arrange(cmd) }
                b.isEnabled = c.canArrange(cmd)
                return b
            } + [NSView()], spacing: 2)
        }
        labelled("Align", buttons([.alignLeft, .alignHorizontalCenters, .alignRight, .alignTop, .alignVerticalCenters, .alignBottom]))
        labelled("Distribute", buttons([.distributeHorizontally, .distributeVertically]))
        labelled("Same Size", buttons([.sameWidth, .sameHeight]))
        note("Edges align to the outermost one. Same size copies the item selected first. Also in the Arrange menu.")
    }

    // MARK: tabs

    /// One row per tab: show on the canvas, title, move, delete; and Add Tab.
    func tabsSection(_ tabView: STUINode) {
        guard let c = controller else { return }
        header("Tabs")
        for (i, tab) in tabView.children.enumerated() where tab.kind == "Tab" {
            let show = NSButton(radioButtonWithTitle: "", target: nil, action: nil)
            let st = ClosureTarget { [weak c] _ in c?.showTab(tab) }
            retained.append(st)
            show.target = st
            show.action = #selector(ClosureTarget.fire(_:))
            show.controlSize = .small
            show.toolTip = "Show this tab on the canvas"
            show.state = c.shownTab(of: tabView) === tab ? .on : .off
            controls["tab.\(i).show"] = show
            refreshers.append { [weak show, weak c] in show?.state = c?.shownTab(of: tabView) === tab ? .on : .off }
            let title = field("tab.\(i).title", tab.props["title"]?.string ?? "Tab", refresh: { tab.props["title"]?.string ?? "Tab" }) { [weak c] in c?.renameTab(tab, $0) }
            let up = iconButton("chevron.up", "Move the tab left", name: "tab.\(i).up") { [weak c] in c?.moveTab(tab, by: -1) }
            let down = iconButton("chevron.down", "Move the tab right", name: "tab.\(i).down") { [weak c] in c?.moveTab(tab, by: 1) }
            let del = iconButton("minus", "Delete the tab and its contents", name: "tab.\(i).delete") { [weak c] in c?.removeTab(tab) }
            up.isEnabled = i > 0
            down.isEnabled = i < tabView.children.count - 1
            labelled("\(i + 1)", EditorFactory.row([show, title, up, down, del], spacing: 3))
        }
        let t = ClosureTarget { [weak c] _ in c?.addTab(to: tabView) }
        retained.append(t)
        let add = NSButton(title: "Add Tab", target: t, action: #selector(ClosureTarget.fire(_:)))
        add.bezelStyle = .push
        add.controlSize = .small
        add.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        add.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        add.imagePosition = .imageLeading
        controls["tabs.add"] = add
        labelled("", EditorFactory.row([add, NSView()]))
    }

    // MARK: pins

    /// "Use pins" and, when on, the editors of `props.pins`. With pins the anchor buttons are disabled.
    func pinsSection(_ node: STUINode, anchorButtons: [NSView]) {
        guard let c = controller, let parent = node.parent else { return }
        let d = c.uiDocument
        let on = node.props["pins"] != nil
        pinsShown = on
        let enable = EditorFactory.checkbox("Use pins (constraints)", on, retain: &retained) { use in
            if use { d.enablePins(node) } else { d.setPins(node, nil, fit: .refit, name: "Use Anchors") }
        }
        enable.toolTip = "Pins keep distances to the parent or to a sibling, centre the component, and limit its size. They replace the anchors."
        controls["pins.enabled"] = enable
        labelled("Pins", enable)
        guard on else { return }
        for b in anchorButtons { (b as? NSButton)?.isEnabled = false }
        func pins() -> STUIPins { node.pins ?? STUIPins() }
        func number(_ s: String) -> Double? { Double(s.trimmingCharacters(in: .whitespaces)) }

        let siblings = parent.children.filter { $0 !== node && $0.frame != nil }.map { $0.id }
        for edge in STUIPins.Edge.allCases {
            let name = "pin." + edge.rawValue
            let check = EditorFactory.checkbox(edge.rawValue.capitalized, pins()[edge] != nil, retain: &retained) { use in
                var p = pins()
                p[edge] = use ? STUIPin(0) : nil
                d.setPins(node, p, fit: .refit)
            }
            check.widthAnchor.constraint(equalToConstant: 62).isActive = true
            let value = field(name + ".value", pins()[edge].map { EditorFactory.number($0.value) } ?? "", width: 44,
                              refresh: { pins()[edge].map { EditorFactory.number($0.value) } ?? "" }) { s in
                guard var p = node.pins, p[edge] != nil, let v = number(s) else { NSSound.beep(); return }
                p[edge]?.value = v
                d.setPins(node, p, fit: .resolve)
            }
            let to = EditorFactory.popup(["Parent"] + siblings, pins()[edge]?.to ?? "Parent", retain: &retained) { title in
                guard var p = node.pins, p[edge] != nil else { return }
                p[edge]?.to = title == "Parent" ? nil : title
                d.setPins(node, p, fit: .refit)
            }
            to.toolTip = "Measure from the parent's \(edge.rawValue) edge, or from the facing edge of a sibling"
            controls[name] = check
            controls[name + ".to"] = to
            let sync = { [weak check, weak value, weak to] in
                let p = pins()[edge]
                check?.state = p != nil ? .on : .off
                value?.isEnabled = p != nil
                to?.isEnabled = p != nil
                to?.selectItem(withTitle: p?.to ?? "Parent")
            }
            sync()
            refreshers.append(sync)
            labelled("", EditorFactory.row([check, value, to], spacing: 4))
        }

        func center(_ title: String, _ name: String, _ key: WritableKeyPath<STUIPins, Double?>, _ lo: STUIPins.Edge, _ hi: STUIPins.Edge) -> NSButton {
            let b = EditorFactory.checkbox(title, pins()[keyPath: key] != nil, retain: &retained) { use in
                var p = pins()
                p[keyPath: key] = use ? 0 : nil
                // Centring replaces the edge pins of its axis.
                if use { p[lo] = nil; p[hi] = nil }
                d.setPins(node, p, fit: use ? .resolve : .refit)
            }
            controls[name] = b
            refreshers.append { [weak b] in b?.state = pins()[keyPath: key] != nil ? .on : .off }
            return b
        }
        labelled("Center", EditorFactory.row([center("Horizontally", "pin.centerX", \.centerX, .left, .right),
                                              center("Vertically", "pin.centerY", \.centerY, .top, .bottom), NSView()], spacing: 8))

        func limit(_ name: String, _ key: WritableKeyPath<STUIPins, Double?>) -> NSTextField {
            let f = field(name, pins()[keyPath: key].map { EditorFactory.number($0) } ?? "", placeholder: "none", width: 48,
                          refresh: { pins()[keyPath: key].map { EditorFactory.number($0) } ?? "" }) { s in
                var p = pins()
                if s.trimmingCharacters(in: .whitespaces).isEmpty { p[keyPath: key] = nil } else {
                    guard let v = number(s), v >= 0 else { NSSound.beep(); return }
                    p[keyPath: key] = v
                }
                d.setPins(node, p, fit: .resolve)
            }
            return f
        }
        labelled("Min Size", EditorFactory.row([small("w"), limit("pin.minWidth", \.minWidth), small("h"), limit("pin.minHeight", \.minHeight), NSView()]))
        labelled("Max Size", EditorFactory.row([small("w"), limit("pin.maxWidth", \.maxWidth), small("h"), limit("pin.maxHeight", \.maxHeight), NSView()]))
        note("Opposite edges pinned: the size follows the window. Moving the component on the canvas updates the distances.")
    }
}
