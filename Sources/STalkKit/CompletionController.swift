import AppKit
import STalkCore

/// The completion list of a code view: a small child window under the caret. The code view forwards keys to it
/// while it is open (arrows, Return / Tab to accept, Esc to close); typing narrows the list.
@MainActor
final class CompletionController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private unowned let textView: CodeTextView
    private(set) var panel: NSPanel?
    /// The list's window never becomes key, so every click is a "first mouse" click: take it.
    /// A click picks the row at once (no mouse tracking: there is nothing to drag).
    private final class ListTable: NSTableView {
        var onClick: ((Int) -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            let r = row(at: convert(event.locationInWindow, from: nil))
            if r >= 0 { onClick?(r) }
        }
    }
    private let table: NSTableView = ListTable()
    private let footer = NSTextField(labelWithString: "")
    private(set) var items: [STCompletionItem] = []
    private(set) var request: STCompletionRequest?
    /// Start of the word being completed when the list opened; the list closes when the caret leaves it.
    private var anchor = -1
    private var accepting = false
    static let rowHeight: CGFloat = 20
    static let maxRows = 10

    init(_ tv: CodeTextView) {
        textView = tv
        super.init()
    }

    var isVisible: Bool { panel?.isVisible == true }
    var selectedIndex: Int { table.selectedRow }

    // MARK: showing

    /// Opens the list at the caret (the Complete command). Beeps if there is nothing to offer.
    func show() {
        guard compute() else { close(); NSSound.beep(); return }
        anchor = request!.replaceRange.location
        present()
        // The runtime index loads in the background the first time; list again when it is there.
        if !STCompletionEngine.isIndexLoaded {
            STCompletionEngine.warmUp { [weak self] in MainActor.assumeIsolated { if self?.isVisible == true { self?.refresh() } } }
        }
    }

    private func compute() -> Bool {
        let sel = textView.selectedRange()
        guard sel.length == 0, !textView.hasMarkedText() else { return false }
        let (r, list) = STCompletionEngine.completions(text: textView.string, caret: sel.location, selfObject: textView.host?.evaluationReceiver)
        request = r
        items = list
        return r != nil && !list.isEmpty
    }

    /// Recomputes after the text changed. Closes when the caret left the word or nothing matches.
    private func refresh() {
        let selected = table.selectedRow >= 0 && table.selectedRow < items.count ? items[table.selectedRow].label : nil
        guard compute(), request!.replaceRange.location == anchor else { close(); return }
        table.reloadData()
        let row = selected.flatMap { s in items.firstIndex { $0.label == s } } ?? 0
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
        layoutPanel()
    }

    func textDidChange() {
        guard isVisible, !accepting else { return }
        refresh()
    }

    /// The selection changed: close unless the caret is still at the end of the word (typing).
    func selectionDidChange() {
        guard isVisible, !accepting else { return }
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self, self.isVisible, let r = self.request else { return }
                let sel = self.textView.selectedRange()
                if sel.length != 0 || sel.location != NSMaxRange(r.replaceRange) { self.close() }
            }
        }
    }

    private func present() {
        if panel == nil { buildPanel() }
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)
        layoutPanel()
        guard let p = panel, let w = textView.window else { return }
        if p.parent == nil { w.addChildWindow(p, ordered: .above) }
        p.orderFront(nil)
    }

    private func buildPanel() {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 200), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.hidesOnDeactivate = false
        let box = NSVisualEffectView()
        box.material = .menu
        box.state = .active
        box.wantsLayer = true
        box.layer?.cornerRadius = 6
        box.layer?.borderWidth = 1
        box.layer?.borderColor = NSColor.separatorColor.cgColor
        box.layer?.masksToBounds = true

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("item"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = CompletionController.rowHeight
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.style = .plain
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        (table as? ListTable)?.onClick = { [weak self] row in
            self?.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            self?.accept()
        }
        table.refusesFirstResponder = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        footer.font = .systemFont(ofSize: 10)
        footer.textColor = .secondaryLabelColor
        footer.lineBreakMode = .byTruncatingTail
        for v in [scroll, footer] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: box.topAnchor, constant: 3), scroll.leadingAnchor.constraint(equalTo: box.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: box.trailingAnchor), scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -3),
            footer.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8), footer.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -8),
            footer.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -4), footer.heightAnchor.constraint(equalToConstant: 13),
        ])
        p.contentView = box
        panel = p
    }

    private var footerText: String {
        guard let r = request else { return "" }
        let count = "\(items.count) " + (items.count == 1 ? "match" : "matches")
        switch r.position {
        case .expression: return count + " — variables, globals and classes"
        case .symbol: return count + " — selectors"
        case .message: return count + " — " + (r.receiver.isKnown ? "messages to " + r.receiver.summary : "receiver not known: all selectors with this prefix")
        }
    }

    /// Sizes the panel to its rows and puts it under (or above) the line of the caret.
    private func layoutPanel() {
        guard let p = panel, let w = textView.window else { return }
        footer.stringValue = footerText
        let rows = min(items.count, CompletionController.maxRows)
        let size = NSSize(width: 440, height: CGFloat(rows) * CompletionController.rowHeight + 26)
        let caret = textView.firstRect(forCharacterRange: NSRange(location: max(anchor, 0), length: 0), actualRange: nil)
        var origin = NSPoint(x: caret.minX - 8, y: caret.minY - 3 - size.height)
        if let visible = (w.screen ?? NSScreen.main)?.visibleFrame {
            if origin.y < visible.minY { origin.y = caret.maxY + 3 }
            origin.x = max(visible.minX, min(origin.x, visible.maxX - size.width))
        }
        p.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    func close() {
        guard let p = panel, p.isVisible || p.parent != nil else { return }
        p.parent?.removeChildWindow(p)
        p.orderOut(nil)
        request = nil
        items = []
    }

    // MARK: keys

    /// Handles a key while the list is open. False: the code view handles it as usual.
    func handleKey(_ event: NSEvent) -> Bool {
        guard isVisible else { return false }
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty else { return false }
        switch event.keyCode {
        case 125: move(1); return true            // down
        case 126: move(-1); return true           // up
        case 121: move(CompletionController.maxRows - 1); return true    // page down
        case 116: move(-(CompletionController.maxRows - 1)); return true // page up
        case 36, 76, 48: accept(); return true    // return, enter, tab
        case 53: close(); return true             // esc
        default: return false
        }
    }

    private func move(_ by: Int) {
        guard !items.isEmpty else { return }
        let row = max(0, min(items.count - 1, table.selectedRow + by))
        table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        table.scrollRowToVisible(row)
    }

    /// Inserts the selected item over the typed prefix and selects its first placeholder.
    func accept() {
        guard let r = request, table.selectedRow >= 0, table.selectedRow < items.count else { close(); return }
        let item = items[table.selectedRow]
        accepting = true
        defer { accepting = false }
        close()
        textView.insertCompletion(item.insertion, replacing: r.replaceRange)
    }

    // MARK: table

    func numberOfRows(in tableView: NSTableView) -> Int { items.count }

    /// The list never becomes key: draw its selection as active anyway.
    private final class RowView: NSTableRowView {
        override var isEmphasized: Bool { get { true } set {} }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let c = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let name = NSTextField(labelWithString: "")
            name.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            name.lineBreakMode = .byTruncatingTail
            let detail = NSTextField(labelWithString: "")
            detail.font = .systemFont(ofSize: 11)
            detail.textColor = .secondaryLabelColor
            detail.alignment = .right
            detail.lineBreakMode = .byTruncatingHead
            detail.identifier = NSUserInterfaceItemIdentifier("detail")
            for v in [name, detail] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
            cell.textField = name
            name.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            detail.setContentHuggingPriority(.defaultHigh, for: .horizontal)
            NSLayoutConstraint.activate([
                name.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8), name.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                detail.leadingAnchor.constraint(greaterThanOrEqualTo: name.trailingAnchor, constant: 10),
                detail.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -10), detail.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let item = items[row]
        cell.textField?.stringValue = item.label
        (cell.subviews.first { $0.identifier?.rawValue == "detail" } as? NSTextField)?.stringValue = item.detail
        return cell
    }
}
