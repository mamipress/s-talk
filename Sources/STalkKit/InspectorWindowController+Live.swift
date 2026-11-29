import AppKit
import STalkCore

/// Outline view of the inspector: Return starts editing the selected row.
final class InspectorOutlineView: NSOutlineView {
    var onReturn: (() -> Bool)?

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76, onReturn?() == true { return }
        super.keyDown(with: event)
    }
}

/// Live update (rows are read again from their owners) and editing of values.
extension InspectorWindowController {
    static let autoRefreshKey = "STalkInspectorAutoRefresh"
    public static let refreshInterval: TimeInterval = 0.5

    /// The persisted Auto Refresh setting (on unless switched off).
    static var autoRefreshDefault: Bool { UserDefaults.standard.object(forKey: autoRefreshKey) as? Bool ?? true }

    public var isAutoRefreshOn: Bool { autoRefreshCheckbox.state == .on }

    // MARK: timer

    func startRefreshTimer() {
        guard refreshTimer == nil, let w = window else { return }
        // Weak target: the timer never keeps the window controller (and the inspected objects) alive.
        let t = Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshTimerFired() }
        }
        t.tolerance = 0.1
        RunLoop.main.add(t, forMode: .common)
        refreshTimer = t
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.stopRefreshTimer() }
        }
    }

    func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    /// True while the timer that follows the objects is scheduled (selftests).
    public var isRefreshTimerRunning: Bool { refreshTimer?.isValid == true }

    private func refreshTimerFired() {
        guard isAutoRefreshOn, let w = window, w.isVisible, !w.isMiniaturized else { return }
        // Not in the middle of an evaluation (a paused one is fine: the debugger's tools evaluate then too).
        guard !stalk.interpreter.isEvaluating, !stalk.interpreter.isUnwindPending else { return }
        // Slow getters: a pass that took long is followed by a pause of four times its length.
        let now = Date.timeIntervalSinceReferenceDate
        guard now >= refreshNotBefore else { return }
        refresh()
        let took = Date.timeIntervalSinceReferenceDate - now
        refreshNotBefore = took > 0.05 ? now + took * 5 : 0
    }

    @objc func autoRefreshToggled(_ sender: Any?) {
        UserDefaults.standard.set(isAutoRefreshOn, forKey: Self.autoRefreshKey)
        if isAutoRefreshOn { refresh() }
    }

    @objc public func refreshNow(_ sender: Any?) { refresh() }

    // MARK: refresh

    /// True while a Value cell is being edited (nothing is refreshed then).
    public var isEditingCell: Bool { editingField != nil }

    private var editingField: NSTextField? {
        guard let editor = window?.firstResponder as? NSText, let tf = editor.delegate as? NSTextField, tf.isDescendant(of: outline) else { return nil }
        return tf
    }

    /// Reads the root and the visible rows (and their ancestors) again and updates what changed, in place:
    /// selection, scroll position and expansion stay. Returns the number of rows that changed.
    @discardableResult
    public func refresh() -> Int {
        guard !isEditingCell else { return 0 }
        return quiet {
            var nodes: [InspectorNode] = []
            let rows = outline.rows(in: outline.visibleRect)
            if rows.length > 0, let first = outline.item(atRow: rows.location) {
                var up = outline.parent(forItem: first)
                while let p = up as? InspectorNode { nodes.insert(p, at: 0); up = outline.parent(forItem: p) }
            }
            if nodes.first !== root { nodes.insert(root, at: 0) }
            for r in rows.location..<NSMaxRange(rows) {
                if let n = outline.item(atRow: r) as? InspectorNode, n !== root { nodes.append(n) }
            }
            var changed = 0
            for n in nodes where n === root || outline.row(forItem: n) >= 0 { changed += refresh(n) }
            return changed
        }
    }

    /// Reads one row again. Returns 1 if anything about it changed.
    private func refresh(_ n: InspectorNode) -> Int {
        if n.isGroup { return 0 }
        let reading: InspectorReading
        if case .fixed = n.source {
            // The root (and placeholders): the same object; only its description may differ.
            reading = InspectorReading(value: n.value, raw: n.raw, display: n.displayOverride)
        } else {
            reading = n.source.read()
        }
        if reading.missing {
            // The slot, index or key is gone: the rows of the parent are rebuilt.
            guard let parent = outline.parent(forItem: n) as? InspectorNode else { return 0 }
            rebuild(parent)
            reloadStructure(parent)
            return 1
        }
        let oldText = n.shownText, oldClass = n.classText, wasExpandable = n.isExpandable
        let replaced = n.apply(reading)
        if n.isLoaded && (replaced || n.shapeChanged) {
            // Another object, or a collection that grew or shrank: its rows are rebuilt (kept where names match).
            if outline.isItemExpanded(n) { rebuild(n) } else { n.unload() }
            reloadStructure(n)
            return 1
        }
        if n.isExpandable != wasExpandable { reloadStructure(n); return 1 }
        if n.valueText != oldText || n.classText != oldClass { outline.reloadItem(n); return 1 }
        return 0
    }

    /// Rebuilds the loaded children of a row and, recursively, of the kept children that got a new owner or value.
    private func rebuild(_ n: InspectorNode) {
        n.rebuildChildren()
        for c in n.loadedChildren where c.stale {
            c.stale = false
            guard c.isLoaded else { continue }
            if outline.isItemExpanded(c) { rebuild(c) } else { c.unload() }
        }
    }

    /// Reloads a row and its children in the outline, keeping the selected row and the expanded rows.
    private func reloadStructure(_ n: InspectorNode) {
        let selected = outline.selectedRow >= 0 ? outline.item(atRow: outline.selectedRow) as? InspectorNode : nil
        var expanded: [InspectorNode] = []
        func collect(_ x: InspectorNode) {
            for c in x.loadedChildren where outline.isItemExpanded(c) { expanded.append(c); collect(c) }
        }
        if outline.isItemExpanded(n) { collect(n) }
        outline.reloadItem(n, reloadChildren: true)
        for e in expanded where outline.row(forItem: e) >= 0 && !outline.isItemExpanded(e) { outline.expandItem(e) }
        if let s = selected {
            let row = outline.row(forItem: s)
            if row != outline.selectedRow {
                if row >= 0 { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) } else { outline.deselectAll(nil) }
            }
        }
    }

    // MARK: editing

    private var valueColumnIndex: Int { outline.column(withIdentifier: Self.valueColumn) }

    /// Starts editing the Value cell of the selected row (Return). False if the row is not editable.
    @discardableResult
    public func beginEditingSelectedRow() -> Bool {
        guard outline.selectedRow >= 0, let n = outline.item(atRow: outline.selectedRow) as? InspectorNode else { return false }
        return beginEditing(n)
    }

    /// Starts editing the Value cell of a row. False if the row is not shown or not editable.
    @discardableResult
    public func beginEditing(_ node: InspectorNode) -> Bool {
        let row = outline.row(forItem: node)
        guard row >= 0, valueColumnIndex >= 0, quiet({ node.isEditable }) else { return false }
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        outline.editColumn(valueColumnIndex, row: row, with: nil, select: true)
        return isEditingCell
    }

    /// The field editor of the Value cell being edited (selftests type into it).
    public var cellEditor: NSText? { editingField?.currentEditor() }

    /// Why a row cannot be edited (nil for editable rows).
    public func reasonNotEditable(_ node: InspectorNode) -> String? {
        if case .readOnly(let why) = quiet({ node.editability }) { return why }
        return nil
    }

    private func node(of control: NSControl) -> InspectorNode? {
        let row = outline.row(for: control)
        return row >= 0 ? outline.item(atRow: row) as? InspectorNode : nil
    }

    // Return commits; Esc, Tab and clicking elsewhere cancel (the value is written only on Return).
    public func controlTextDidEndEditing(_ obj: Notification) {
        guard let tf = obj.object as? NSTextField, let n = node(of: tf) else { return }
        let movement = (obj.userInfo?["NSTextMovement"] as? Int) ?? NSTextMovement.other.rawValue
        let text = tf.stringValue
        tf.stringValue = n.valueText
        let commit = movement == NSTextMovement.return.rawValue
        // On the next turn: the field is still ending its edit, and writing reloads rows.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            if commit { self.commitEdit(n, text: text) }
            if !self.isEditingCell, let w = self.window, w.firstResponder === w { w.makeFirstResponder(self.outline) }
        }
    }

    public func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)), let n = node(of: control) else { return false }
        control.abortEditing()
        (control as? NSTextField)?.stringValue = n.valueText
        window?.makeFirstResponder(outline)
        return true
    }

    /// Evaluates `text` with `self` = the owner of the row, checks the value against the declared type and writes
    /// it through the setter. Errors and mismatches leave the object unchanged and go to the status line (the
    /// debugger does not open). Returns true if the value was written.
    @discardableResult
    public func commitEdit(_ node: InspectorNode, text: String) -> Bool {
        let I = stalk.interpreter
        statusLabel.stringValue = ""
        statusLabel.toolTip = nil
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        func report(_ message: String) -> Bool {
            statusLabel.stringValue = message
            statusLabel.toolTip = message
            return false
        }
        if let why = reasonNotEditable(node) { return report("\(node.name) is not editable: \(why)") }
        do {
            let value = try I.withoutDebugger { try I.evaluate(text, name: "Inspector", receiver: node.source.owner).value }
            if let m = quiet({ InspectorEdit.mismatch(value, for: node) }) { return report(m) }
            try I.withoutDebugger { try InspectorEdit.write(value, to: node) }
        } catch let e as STError {
            if STInterpreter.isTermination(e) { return false }
            return report("\(node.name): \(e.fullDescription) — not changed")
        } catch let e as InspectorEditError {
            return report(e.message)
        } catch {
            if STInterpreter.isTermination(error) { return false }
            return report("\(node.name): \(error)")
        }
        // The setter may have normalised the value (and changed other rows): read again.
        quiet { _ = refresh(node) }
        refresh()
        return true
    }
}
