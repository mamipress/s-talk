import AppKit
import STalkCore

/// Frames and variables tables of the debugger window.
extension DebuggerWindowController: NSTableViewDataSource, NSTableViewDelegate {
    public func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === framesTable ? pause.frames.count : variables.count
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell." + col.identifier.rawValue)
        let cell: NSTableCellView
        if let c = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 3),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -3),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let tf = cell.textField!
        tf.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        tf.textColor = .labelColor
        tf.isEditable = false
        tf.target = nil
        tf.action = nil
        if tableView === framesTable {
            let f = pause.frames[row]
            tf.stringValue = f.name
            tf.toolTip = "\(f.name) — \(f.source.name):\(f.line)"
        } else {
            let v = variables[row]
            switch col.identifier.rawValue {
            case "name":
                tf.stringValue = v.name
                tf.textColor = v.kind == .instanceVariable || v.kind == .outer || v.kind == .receiver ? .secondaryLabelColor : .labelColor
            default:
                tf.stringValue = SafeDisplay.text(v.value)
                tf.font = .monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
                tf.toolTip = tf.stringValue
                // Editing a value evaluates the text in the frame and assigns the result (not for self).
                if v.kind != .receiver && pause.isActive {
                    tf.isEditable = true
                    tf.tag = row
                    tf.target = self
                    tf.action = #selector(variableEdited(_:))
                }
            }
        }
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        if (notification.object as? NSTableView) === framesTable { frameSelectionChanged() }
    }

    func reloadVariables() {
        guard let f = selectedFrame, f.isValid else { variables = []; variablesTable.reloadData(); return }
        variables = STalk.shared.interpreter.withoutDebugger { f.variables }
        variablesTable.reloadData()
    }

    /// Display rows of the variables pane (name, value text): for tests and scripting.
    public var variableRows: [(name: String, value: String)] { variables.map { ($0.name, SafeDisplay.text($0.value)) } }

    /// The editable value field of a variable row (as the table shows it).
    public func valueField(row: Int) -> NSTextField? {
        guard let col = variablesTable.tableColumns.firstIndex(where: { $0.identifier.rawValue == "value" }) else { return nil }
        variablesTable.layoutSubtreeIfNeeded()
        return (variablesTable.view(atColumn: col, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField
    }

    @objc func variableEdited(_ sender: NSTextField) {
        let row = sender.tag
        guard row >= 0, row < variables.count, let f = selectedFrame, f.isValid else { return }
        let name = variables[row].name
        do {
            let v = try f.evaluate(sender.stringValue)
            try f.setVariable(name, v)
            evalStatus.stringValue = ""
        } catch is STTerminated {
        } catch let e as STError {
            evalStatus.stringValue = "\(name): " + e.fullDescription
        } catch {
            evalStatus.stringValue = "\(name): \(error)"
        }
        reloadVariables()
    }

    @objc func inspectVariable(_ sender: Any?) {
        let row = variablesTable.clickedRow >= 0 ? variablesTable.clickedRow : variablesTable.selectedRow
        guard row >= 0, row < variables.count else { return }
        STalk.shared.inspect(variables[row].value)
    }
}

/// The Return… sheet: an expression evaluated in the selected frame.
@MainActor
public final class DebuggerReturnSheet: NSObject {
    public let window: NSWindow
    public let field = NSTextField(string: "nil")
    public let okButton = NSButton(title: "Return", target: nil, action: nil)
    public let cancelButton = NSButton(title: "Cancel", target: nil, action: nil)
    private let done: (String?) -> Void

    init(frameName: String, done: @escaping (String?) -> Void) {
        self.done = done
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
        super.init()
        let label = NSTextField(labelWithString: "Return from \(frameName) the value of:")
        label.lineBreakMode = .byTruncatingMiddle
        field.font = CodeTextView.font
        okButton.keyEquivalent = "\r"
        cancelButton.keyEquivalent = "\u{1b}"
        for b in [okButton, cancelButton] { b.bezelStyle = .rounded; b.target = self }
        okButton.action = #selector(ok(_:))
        cancelButton.action = #selector(cancel(_:))
        let buttons = NSStackView(views: [NSView(), cancelButton, okButton])
        let stack = NSStackView(views: [label, field, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18)
        for v in [label, field, buttons] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -36).isActive = true
        }
        window.contentView = stack
        window.initialFirstResponder = field
    }

    @objc func ok(_ sender: Any?) { done(field.stringValue) }
    @objc func cancel(_ sender: Any?) { done(nil) }
}
