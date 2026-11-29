import AppKit
import STalkUI

/// Component palette: grouped by category (AppKit) or provider (others), with a filter field. Double-click adds the
/// component to the canvas; dragging drops it onto a container.
@MainActor
final class PaletteView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSSearchFieldDelegate {
    final class Group: NSObject { let title: String; var items: [STUIComponent]; init(_ t: String, _ i: [STUIComponent]) { title = t; items = i } }
    final class Entry: NSObject { let component: STUIComponent; init(_ c: STUIComponent) { component = c } }

    let filterField = NSSearchField()
    let outline = NSOutlineView()
    private(set) var groups: [Group] = []
    private var entries: [String: Entry] = [:]
    /// Called with a kind on double-click.
    var onAdd: ((String) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        filterField.placeholderString = "Filter"
        filterField.delegate = self
        filterField.controlSize = .small
        filterField.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.style = .sourceList
        // Floating group rows are drawn over the first rows of their group after scrolling.
        outline.floatsGroupRows = false
        outline.rowSizeStyle = .small
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        col.resizingMask = .autoresizingMask
        outline.dataSource = self
        outline.delegate = self
        outline.target = self
        outline.doubleAction = #selector(doubleClicked(_:))
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        for v in [filterField, scroll] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            filterField.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            filterField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            filterField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            scroll.topAnchor.constraint(equalTo: filterField.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        NotificationCenter.default.addObserver(forName: STUIRegistry.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        reload()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    func reload() {
        let q = filterField.stringValue.lowercased()
        var ordered: [Group] = []
        for c in STUIRegistry.shared.paletteComponents {
            if !q.isEmpty && !c.displayName.lowercased().contains(q) && !c.kind.lowercased().contains(q) { continue }
            let title = c.provider == AppKitProvider.providerName ? c.category : c.provider
            if let g = ordered.first(where: { $0.title == title }) { g.items.append(c) } else { ordered.append(Group(title, [c])) }
        }
        groups = ordered
        outline.reloadData()
        for g in groups { outline.expandItem(g) }
    }

    override func layout() {
        super.layout()
        outline.sizeLastColumnToFit()
    }

    /// Kinds currently listed (selftests).
    var listedKinds: [String] { groups.flatMap { $0.items.map { $0.kind } } }
    var groupTitles: [String] { groups.map { $0.title } }

    func controlTextDidChange(_ obj: Notification) { reload() }

    private func entry(_ c: STUIComponent) -> Entry {
        if let e = entries[c.kind], e.component === c { return e }
        let e = Entry(c)
        entries[c.kind] = e
        return e
    }

    @objc func doubleClicked(_ sender: Any?) {
        guard let e = outline.item(atRow: outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow) as? Entry else { return }
        onAdd?(e.component.kind)
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let g = item as? Group { return g.items.count }
        return item == nil ? groups.count : 0
    }
    func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let g = item as? Group { return entry(g.items[index]) }
        return groups[index]
    }
    func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { item is Group }
    func outlineView(_ o: NSOutlineView, isGroupItem item: Any) -> Bool { item is Group }
    func outlineView(_ o: NSOutlineView, shouldSelectItem item: Any) -> Bool { item is Entry }

    func outlineView(_ o: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let cell = NSTableCellView()
        let tf = NSTextField(labelWithString: "")
        tf.lineBreakMode = .byTruncatingTail
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        if let g = item as? Group {
            tf.stringValue = g.title.uppercased()
            tf.font = .systemFont(ofSize: 10, weight: .semibold)
            tf.textColor = .secondaryLabelColor
            NSLayoutConstraint.activate([tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                                         tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor), tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            return cell
        }
        guard let e = item as? Entry else { return nil }
        let iv = NSImageView()
        iv.image = NSImage(systemSymbolName: e.component.symbol, accessibilityDescription: nil) ?? NSImage(systemSymbolName: "square", accessibilityDescription: nil)
        iv.contentTintColor = .secondaryLabelColor
        iv.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(iv)
        cell.imageView = iv
        tf.stringValue = e.component.displayName
        tf.font = .systemFont(ofSize: 12)
        cell.toolTip = "\(e.component.kind) (\(e.component.provider)) — double-click or drag onto the canvas"
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 16), iv.heightAnchor.constraint(equalToConstant: 16),
            tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 6), tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineView(_ o: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let e = item as? Entry else { return nil }
        let pi = NSPasteboardItem()
        pi.setString(e.component.kind, forType: .stuiKind)
        return pi
    }
}

/// The uiDocument's node tree. Selecting a row selects the node; rows can be dragged to reorder or reparent.
@MainActor
final class HierarchyView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    weak var controller: BuilderWindowController?
    private var syncing = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("c"))
        outline.addTableColumn(col)
        outline.outlineTableColumn = col
        outline.headerView = nil
        outline.rowSizeStyle = .small
        outline.allowsMultipleSelection = true
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        col.resizingMask = .autoresizingMask
        outline.dataSource = self
        outline.delegate = self
        outline.registerForDraggedTypes([.stuiNodeID])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        let scroll = NSScrollView(frame: bounds)
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        addSubview(scroll)
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private var root: STUINode? { controller?.uiDocument.root }

    override func layout() {
        super.layout()
        outline.sizeLastColumnToFit()
    }

    func reload() {
        syncing = true
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        syncing = false
        syncSelection()
    }

    func syncSelection() {
        guard let c = controller else { return }
        syncing = true
        var rows = IndexSet()
        for n in c.selection { let r = outline.row(forItem: n); if r >= 0 { rows.insert(r) } }
        outline.selectRowIndexes(rows, byExtendingSelection: false)
        if let f = rows.first { outline.scrollRowToVisible(f) }
        syncing = false
    }

    /// Indented lines "id (Kind)" (selftests).
    var lines: [String] {
        guard let r = root else { return [] }
        func walk(_ n: STUINode, _ d: Int) -> [String] { [String(repeating: "  ", count: d) + "\(n.id) (\(n.kind))"] + n.children.flatMap { walk($0, d + 1) } }
        return walk(r, 0)
    }

    func outlineView(_ o: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        if let n = item as? STUINode { return n.children.count }
        return root == nil ? 0 : 1
    }
    func outlineView(_ o: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        if let n = item as? STUINode { return n.children[index] }
        return root!
    }
    func outlineView(_ o: NSOutlineView, isItemExpandable item: Any) -> Bool { !((item as? STUINode)?.children.isEmpty ?? true) }

    func outlineView(_ o: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let n = item as? STUINode else { return nil }
        let cell = NSTableCellView()
        let iv = NSImageView()
        let comp = STUIRegistry.shared.component(n.kind)
        iv.image = NSImage(systemSymbolName: comp?.symbol ?? "questionmark.square.dashed", accessibilityDescription: nil)
        iv.contentTintColor = comp == nil ? .systemOrange : .secondaryLabelColor
        let tf = NSTextField(labelWithString: "")
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let s = NSMutableAttributedString(string: n.id, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.labelColor, .paragraphStyle: para])
        s.append(NSAttributedString(string: "  " + n.kind + (n.outlet.map { " → \($0)" } ?? ""),
                                    attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
        tf.attributedStringValue = s
        tf.lineBreakMode = .byTruncatingTail
        tf.maximumNumberOfLines = 1
        tf.cell?.wraps = false
        tf.cell?.usesSingleLineMode = true
        for v in [iv, tf] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
        cell.imageView = iv
        cell.textField = tf
        NSLayoutConstraint.activate([
            iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            iv.widthAnchor.constraint(equalToConstant: 14), iv.heightAnchor.constraint(equalToConstant: 14),
            tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4), tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !syncing, let c = controller else { return }
        let nodes = outline.selectedRowIndexes.compactMap { outline.item(atRow: $0) as? STUINode }
        c.select(nodes, fromOutline: true)
    }

    // MARK: drag to reorder / reparent

    func outlineView(_ o: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let n = item as? STUINode, !n.isRoot else { return nil }
        let pi = NSPasteboardItem()
        pi.setString(n.id, forType: .stuiNodeID)
        return pi
    }

    private func dragged(_ info: NSDraggingInfo) -> STUINode? {
        guard let id = info.draggingPasteboard.string(forType: .stuiNodeID) else { return nil }
        return root?.node(withID: id)
    }

    func outlineView(_ o: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard let n = dragged(info), let target = item as? STUINode, target !== n, !target.isDescendant(of: n),
              let comp = STUIRegistry.shared.component(target.kind), comp.accepts(child: n.kind) else { return [] }
        return .move
    }

    func outlineView(_ o: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard let n = dragged(info), let target = item as? STUINode else { return false }
        controller?.move(n, to: target, index: index < 0 ? nil : index)
        return true
    }
}
