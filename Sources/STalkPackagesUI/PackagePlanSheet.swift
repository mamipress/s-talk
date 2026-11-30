import AppKit
import STalkCore
import STalkKit
import STalkPackages

/// The confirmation shown before a package change is written: packages added, updated and removed, the classes
/// they define, extensions of existing (Cocoa) classes, name collisions and replaced Cocoa methods (Apply is disabled
/// while there are any; clicking a place opens it).
@MainActor
public final class PackagePlanSheet: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    public struct Row {
        public enum Kind { case heading, item, warningHeading, collision, location, note }
        public let kind: Kind
        public let text: String
        let file: String?
        let line: Int
        let column: Int
        init(_ kind: Kind, _ text: String, file: String? = nil, line: Int = 0, column: Int = 0) {
            self.kind = kind; self.text = text; self.file = file; self.line = line; self.column = column
        }
    }

    public let window: NSWindow
    public let plan: STPackagePlan
    public private(set) var rows: [Row] = []
    let table = NSTableView()
    public let applyButton = NSButton(title: "Apply", target: nil, action: nil)
    private let root: String
    private let done: (Bool) -> Void

    init(plan: STPackagePlan, before: [String: STDefinitionSummary], root: String, done: @escaping (Bool) -> Void) {
        self.plan = plan
        self.root = root
        self.done = done
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 440), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: 460, height: 300)
        super.init()
        rows = PackagePlanSheet.rows(plan, before: before, root: root)

        let title = NSTextField(labelWithString: "Confirm Package Changes")
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: PackagePlanSheet.subtitle(plan))
        subtitle.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        subtitle.textColor = plan.canApply ? .secondaryLabelColor : .systemRed

        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("row"))
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.headerView = nil
        table.dataSource = self
        table.delegate = self
        table.rowSizeStyle = .custom
        table.rowHeight = 20
        table.intercellSpacing = NSSize(width: 0, height: 2)
        table.selectionHighlightStyle = .none
        table.target = self
        table.action = #selector(rowClicked(_:))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.backgroundColor = .textBackgroundColor
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .bezelBorder

        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancel(_:)))
        cancel.bezelStyle = .rounded
        cancel.keyEquivalent = "\u{1b}"
        applyButton.bezelStyle = .rounded
        applyButton.keyEquivalent = plan.canApply ? "\r" : ""
        applyButton.target = self
        applyButton.action = #selector(apply(_:))
        applyButton.isEnabled = plan.canApply
        applyButton.toolTip = plan.canApply ? "Write Packages/, stalk.json and stalk.lock and load the new definitions"
            : "Resolve the problems listed in red first"

        let content = NSView(frame: window.contentLayoutRect)
        for v in [title, subtitle, scroll, cancel, applyButton] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            title.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            subtitle.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 4),
            subtitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            subtitle.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: subtitle.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            applyButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 14),
            applyButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            applyButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
            cancel.trailingAnchor.constraint(equalTo: applyButton.leadingAnchor, constant: -8),
            cancel.centerYAnchor.constraint(equalTo: applyButton.centerYAnchor),
            applyButton.widthAnchor.constraint(greaterThanOrEqualTo: cancel.widthAnchor),
        ])
        window.contentView = content
        // Fit short plans.
        let wanted = CGFloat(rows.count) * 22 + 150
        window.setContentSize(NSSize(width: 600, height: min(max(wanted, 300), 560)))
    }

    /// The text under the title: a note, or (in red) why the changes cannot be applied.
    public static func subtitle(_ plan: STPackagePlan) -> String {
        if plan.canApply { return "Nothing is written until you click Apply. Package files only define classes and methods; nothing in them runs." }
        var why: [String] = []
        if !plan.collisions.isEmpty { why.append("two places would define the same name") }
        if !plan.cocoaReplacements.isEmpty { why.append("a package would replace a method of a Cocoa class") }
        return "These changes cannot be applied: \(why.joined(separator: ", and ")). Click a place to open it."
    }

    /// The lines of the sheet as text (selftests): headings as they are, items indented.
    public var lines: [String] {
        rows.map { r in
            switch r.kind {
            case .heading, .warningHeading: return r.text
            case .location: return "    " + r.text
            default: return "  " + r.text
            }
        }
    }

    static func rows(_ plan: STPackagePlan, before: [String: STDefinitionSummary], root: String) -> [Row] {
        var out: [Row] = []
        let collisions = plan.collisions.flatMap { [$0] + $0.others }
        if !collisions.isEmpty {
            out.append(Row(.warningHeading, "Name collisions — resolve these first"))
            for c in collisions {
                out.append(Row(.collision, "\(c.name) is defined in two places:"))
                out.append(Row(.location, place(c.firstFile, c.firstLine, root: root), file: c.firstFile, line: c.firstLine, column: c.firstColumn))
                out.append(Row(.location, place(c.file ?? "", c.line, root: root), file: c.file, line: c.line, column: c.column))
            }
        }
        if !plan.cocoaReplacements.isEmpty {
            out.append(Row(.warningHeading, "Methods of Cocoa classes that would be replaced — packages may not do that"))
            for r in plan.cocoaReplacements {
                out.append(Row(.collision, "\(r.methodName) would be replaced by:"))
                out.append(Row(.location, place(r.file, r.line, root: root), file: r.file, line: r.line, column: r.column))
            }
        }
        if !plan.changes.isEmpty {
            out.append(Row(.heading, "Packages"))
            for c in plan.changes { out.append(Row(.item, PackageOperation.describe(c).replacingOccurrences(of: "Added", with: "Add")
                .replacingOccurrences(of: "Updated", with: "Update").replacingOccurrences(of: "Removed", with: "Remove")
                .replacingOccurrences(of: "Installed", with: "Install") + (c.kind == .remove ? "" : "  (\(c.source))"))) }
        }
        let fresh = plan.newClasses.filter { !(before[$0.package]?.classes.contains($0.className) ?? false) }
        let again = plan.newClasses.filter { before[$0.package]?.classes.contains($0.className) ?? false }
        if !fresh.isEmpty {
            out.append(Row(.heading, "New classes"))
            for c in fresh { out.append(Row(.item, "\(c.className)  (\(c.package))")) }
        }
        if !again.isEmpty {
            out.append(Row(.heading, "Classes that are replaced"))
            for c in again { out.append(Row(.item, "\(c.className)  (\(c.package))")) }
        }
        if !plan.extensionsOfExistingClasses.isEmpty {
            out.append(Row(.heading, "Extensions of existing classes (they apply to every object of the class)"))
            for e in plan.extensionsOfExistingClasses {
                out.append(Row(.item, "\(e.className)  (\(e.package)): \(e.selectors.count) method\(e.selectors.count == 1 ? "" : "s") — \(e.selectors.joined(separator: " "))"))
            }
        }
        let removed = plan.changes.filter { $0.kind == .remove }.flatMap { PackageOperation.condense(PackageOperation.names(before[$0.name] ?? STDefinitionSummary())) }
        if !removed.isEmpty {
            out.append(Row(.heading, "Removed (stays loaded until s-talk is restarted)"))
            for n in removed { out.append(Row(.item, n)) }
        }
        if !plan.prepared.notes.isEmpty {
            out.append(Row(.heading, "Notes"))
            for n in plan.prepared.notes { out.append(Row(.note, n)) }
        }
        if out.isEmpty { out.append(Row(.item, "No changes.")) }
        return out
    }

    static func place(_ file: String, _ line: Int, root: String) -> String {
        let r = file.hasPrefix(root + "/") ? String(file.dropFirst(root.count + 1)) : file
        if let pkg = STProjectLayout.packageName(ofFile: file, root: root) { return "\(r):\(line)  (package \(pkg))" }
        return "\(r):\(line)"
    }

    // MARK: actions

    @objc func cancel(_ sender: Any?) { done(false) }

    @objc func apply(_ sender: Any?) {
        guard plan.canApply else { NSSound.beep(); return }
        done(true)
    }

    /// Clicks Apply / Cancel (selftests).
    public func clickApply() { apply(nil) }
    public func clickCancel() { cancel(nil) }

    @objc func rowClicked(_ sender: Any?) {
        let i = table.clickedRow
        guard i >= 0 else { return }
        openLocation(row: i)
    }

    /// Opens the place of a location row: the project editor for files of the project, a read-only view of the
    /// staged copy for package files that are not installed yet (or differ from the installed ones).
    @discardableResult
    public func openLocation(row i: Int) -> Bool {
        guard i < rows.count, rows[i].kind == .location, let file = rows[i].file else { return false }
        let r = rows[i]
        if let pkg = STProjectLayout.packageName(ofFile: file, root: root) {
            let rel = String(file.dropFirst((root as NSString).appendingPathComponent(STProjectLayout.packagesFolder).count + 1))
            let staged = (plan.prepared.stagedPackages as NSString).appendingPathComponent(rel)
            let installed = try? String(contentsOfFile: file, encoding: .utf8)
            if let text = try? String(contentsOfFile: staged, encoding: .utf8), text != installed {
                PackageFilePreview.show(text: text, title: "\((file as NSString).lastPathComponent) — \(pkg) (not installed)", line: r.line, column: r.column)
                return true
            }
        }
        STalk.shared.openLocation(file: file, line: r.line, column: r.column)
        return true
    }

    // MARK: table

    public func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let r = rows[row]
        let id = NSUserInterfaceItemIdentifier("plan")
        let cell: NSTableCellView
        if let c = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            tf.maximumNumberOfLines = 1
            tf.cell?.wraps = false
            tf.cell?.truncatesLastVisibleLine = true
            tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            let lead = tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8)
            lead.identifier = "lead"
            NSLayoutConstraint.activate([lead, tf.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -6),
                                         tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        }
        let tf = cell.textField!
        var indent: CGFloat = 22
        tf.attributedStringValue = NSAttributedString(string: r.text)
        switch r.kind {
        case .heading:
            indent = 8
            tf.font = .systemFont(ofSize: 11, weight: .semibold)
            tf.textColor = .secondaryLabelColor
        case .warningHeading:
            indent = 8
            tf.font = .systemFont(ofSize: 11, weight: .semibold)
            tf.textColor = .systemRed
        case .item, .note:
            tf.font = .systemFont(ofSize: 12)
            tf.textColor = r.kind == .note ? .secondaryLabelColor : .labelColor
        case .collision:
            tf.font = .systemFont(ofSize: 12, weight: .medium)
            tf.textColor = .labelColor
        case .location:
            indent = 38
            tf.attributedStringValue = NSAttributedString(string: r.text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.linkColor,
                .paragraphStyle: { let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingMiddle; return p }(),
                .underlineStyle: NSUnderlineStyle.single.rawValue])
        }
        tf.toolTip = r.kind == .location ? "Open \(r.text)" : r.text
        cell.constraints.first { $0.identifier == "lead" }?.constant = indent
        return cell
    }
}
