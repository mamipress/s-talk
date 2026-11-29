import AppKit
import STalkCore

/// Inspector: outline of an object's slots, ivars, properties, elements and Swift Mirror children,
/// with an evaluation pane where `self` is the inspected object. Rows follow the live objects (a timer reads
/// the visible rows again) and rows with a setter can be edited (InspectorWindowController+Live.swift).
@MainActor
public final class InspectorWindowController: NSWindowController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTextFieldDelegate, CodeEvaluationHost {
    public let object: AnyObject?
    public let root: InspectorNode
    public let outline: NSOutlineView = InspectorOutlineView()
    public let evalView: CodeTextView
    public let statusLabel = NSTextField(labelWithString: "")
    public let autoRefreshCheckbox = NSButton(checkboxWithTitle: "Auto Refresh", target: nil, action: nil)
    public let refreshButton = NSButton(title: "Refresh", target: nil, action: nil)
    unowned let stalk: STalk
    var refreshTimer: Timer?
    var closeObserver: NSObjectProtocol?
    /// The timer does not refresh before this time (set after a slow pass).
    var refreshNotBefore: TimeInterval = 0

    static let nameColumn = NSUserInterfaceItemIdentifier("name")
    static let valueColumn = NSUserInterfaceItemIdentifier("value")
    static let classColumn = NSUserInterfaceItemIdentifier("class")

    init(stalk: STalk, object: AnyObject?, raw: Any?) {
        self.stalk = stalk
        self.object = object
        root = InspectorNode(name: "self", value: object, raw: raw)
        let (evalScroll, ev) = CodeTextView.make()
        evalView = ev
        evalView.codeName = "Inspector"
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 520),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Inspector — " + SafeDisplay.className(object)
        window.minSize = NSSize(width: 380, height: 280)
        super.init(window: window)
        evalView.host = self

        // Outline
        for (id, title, width) in [(Self.nameColumn, "Name", 230.0), (Self.valueColumn, "Value", 220.0), (Self.classColumn, "Class", 110.0)] {
            let col = NSTableColumn(identifier: id)
            col.title = title
            col.width = width
            col.minWidth = 60
            col.resizingMask = [.userResizingMask, .autoresizingMask]
            outline.addTableColumn(col)
            if id == Self.nameColumn { outline.outlineTableColumn = col }
        }
        outline.dataSource = self
        outline.delegate = self
        outline.usesAlternatingRowBackgroundColors = true
        outline.style = .fullWidth
        outline.rowSizeStyle = .small
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.doubleAction = #selector(openRow(_:))
        outline.target = self
        outline.autosaveExpandedItems = false
        outline.autoresizesOutlineColumn = false
        let outlineScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 640, height: 380))
        outline.frame = NSRect(origin: .zero, size: outlineScroll.contentSize)
        outlineScroll.documentView = outline
        outlineScroll.hasVerticalScroller = true
        outlineScroll.hasHorizontalScroller = false
        outlineScroll.autohidesScrollers = true

        // Evaluation pane
        let hint = NSTextField(labelWithString: "Evaluate with self = inspected object (⌘D Do it, ⌘P Print it, ⌘I Inspect it)")
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        hint.lineBreakMode = .byTruncatingTail
        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .systemRed
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.maximumNumberOfLines = 1
        evalScroll.borderType = .bezelBorder
        // Bottom bar: status (errors of evaluations and edits), Auto Refresh, Refresh (⌘R while this window is key).
        for b in [autoRefreshCheckbox, refreshButton] {
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            b.target = self
            b.setContentHuggingPriority(.required, for: .horizontal)
            b.setContentCompressionResistancePriority(.required, for: .horizontal)
        }
        autoRefreshCheckbox.action = #selector(autoRefreshToggled(_:))
        autoRefreshCheckbox.state = Self.autoRefreshDefault ? .on : .off
        autoRefreshCheckbox.toolTip = "Read the visible rows again about twice a second"
        refreshButton.bezelStyle = .rounded
        refreshButton.action = #selector(refreshNow(_:))
        refreshButton.keyEquivalent = "r"
        refreshButton.keyEquivalentModifierMask = [.command]
        refreshButton.toolTip = "Read the visible rows again now (⌘R)"
        statusLabel.setContentHuggingPriority(.defaultLow - 1, for: .horizontal)
        let bar = NSStackView(views: [statusLabel, autoRefreshCheckbox, refreshButton])
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 8
        let lower = NSStackView(views: [hint, evalScroll, bar])
        lower.orientation = .vertical
        lower.alignment = .leading
        lower.spacing = 4
        lower.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        for v in [hint, evalScroll, bar] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: lower.widthAnchor, constant: -16).isActive = true
        }
        evalScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(outlineScroll)
        split.addArrangedSubview(lower)
        split.setHoldingPriority(.defaultLow - 1, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
        window.contentView = WindowBackgroundView(frame: window.contentLayoutRect)
        split.frame = window.contentLayoutRect
        split.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(split)
        split.setPosition(window.contentLayoutRect.height - 130, ofDividerAt: 0)

        (outline as? InspectorOutlineView)?.onReturn = { [weak self] in self?.beginEditingSelectedRow() ?? false }
        outline.reloadData()
        outline.expandItem(root)
        outline.sizeLastColumnToFit()
        window.center()
        window.makeFirstResponder(evalView)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        window?.contentView?.layoutSubtreeIfNeeded()
        if let clip = outline.enclosingScrollView?.contentView { outline.setFrameSize(NSSize(width: clip.bounds.width, height: outline.frame.height)) }
        outline.sizeLastColumnToFit()
        startRefreshTimer()
    }

    deinit { refreshTimer?.invalidate(); if let o = closeObserver { NotificationCenter.default.removeObserver(o) } }

    // MARK: data source

    // Displaying never opens the debugger: Swift casts and Mirror send -class / -isKindOfClass:, which a Smalltalk
    // class may override (design 4.6).
    func quiet<T>(_ body: () -> T) -> T { stalk.interpreter.withoutDebugger(body) }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        quiet {
            guard let n = item as? InspectorNode else { return 1 }
            return n.children.count
        }
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let n = item as? InspectorNode else { return root }
        return n.children[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        quiet { (item as? InspectorNode)?.isExpandable ?? false }
    }

    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        quiet { cellView(tableColumn, item) }
    }

    private func cellView(_ tableColumn: NSTableColumn?, _ item: Any) -> NSView? {
        let outlineView = outline
        guard let n = item as? InspectorNode, let col = tableColumn else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell." + col.identifier.rawValue)
        let cell: NSTableCellView
        if let c = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let tf = cell.textField!
        tf.isEditable = false
        tf.delegate = nil
        switch col.identifier {
        case Self.nameColumn:
            tf.stringValue = n.name
            tf.font = n.isGroup ? .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold) : .systemFont(ofSize: NSFont.smallSystemFontSize)
            tf.textColor = n.isGroup ? .secondaryLabelColor : .labelColor
        case Self.valueColumn:
            tf.stringValue = n.valueText
            tf.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
            tf.textColor = n.displayOverride?.hasPrefix("<error") == true ? .systemRed : .labelColor
            // Editable rows take an expression (Return or double-click); the tooltip says why a row is not editable.
            switch n.editability {
            case .editable:
                tf.isEditable = true
                tf.delegate = self
                tf.toolTip = n.valueText + "\nReturn or double-click to edit: a Smalltalk expression (\(n.expectedTypeName))"
            case .readOnly(let why):
                tf.toolTip = n.isGroup ? nil : n.valueText + "\nNot editable: " + why
            }
        default:
            tf.stringValue = n.classText
            tf.toolTip = n.realClassText
            tf.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            tf.textColor = .secondaryLabelColor
        }
        return cell
    }

    // MARK: actions

    /// Double-click: the Value cell of an editable row starts editing; anywhere else opens an inspector on the row.
    @objc func openRow(_ sender: Any?) {
        let row = outline.clickedRow, col = outline.clickedColumn
        if row >= 0, col >= 0, outline.tableColumns[col].identifier == Self.valueColumn,
           let n = outline.item(atRow: row) as? InspectorNode, quiet({ n.isEditable }) {
            beginEditing(n)
            return
        }
        openSelectedRow()
    }

    /// Opens an inspector on the clicked (or selected) row's value.
    public func openSelectedRow() {
        let row = outline.clickedRow >= 0 ? outline.clickedRow : outline.selectedRow
        guard row >= 0, let n = outline.item(atRow: row) as? InspectorNode, !n.isGroup else { return }
        stalk.inspect(n.raw ?? n.value)
    }

    /// Expands a node and returns its children (selftests and scripting).
    @discardableResult
    public func expand(_ node: InspectorNode) -> [InspectorNode] {
        outline.expandItem(node)
        return node.children
    }

    // MARK: CodeEvaluationHost

    public var evaluationReceiver: AnyObject? { object }

    public func codeView(_ view: CodeTextView, didFail error: STError) {
        statusLabel.stringValue = error.fullDescription
        statusLabel.toolTip = error.report
        stalk.transcript.post(error.report + "\n", style: .error)
    }

    public func codeView(_ view: CodeTextView, inspect value: AnyObject?) {
        statusLabel.stringValue = ""
        stalk.inspect(value)
    }

    @objc public func doIt(_ sender: Any?) { statusLabel.stringValue = ""; evalView.doIt(sender) }
    @objc public func printIt(_ sender: Any?) { statusLabel.stringValue = ""; evalView.printIt(sender) }
    @objc public func inspectIt(_ sender: Any?) { evalView.inspectIt(sender) }
}
