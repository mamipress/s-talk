import AppKit
import STalkCore
import STalkKit
@preconcurrency import STalkPackages

/// File ▸ Packages…: the packages of one project (STAGE7-PACKAGES-DESIGN 4.9). A table (name, version, source,
/// status), Add… / Remove / Update / Update All / Install, Check for Updates, and the details of the selection.
/// Changes go through `PackageOperation` (fetch off the main thread → confirmation sheet → apply → load).
@MainActor
public final class PackagesWindowController: NSWindowController, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static var byRoot: [String: PackagesWindowController] = [:]

    public private(set) weak var projectWindow: ProjectWindowController?
    public let root: String
    public let table = NSTableView()
    let detail = NSTextView()
    let addButton = NSButton(), removeButton = NSButton(), checkButton = NSButton()
    let updateButton = NSButton(), updateAllButton = NSButton(), installButton = NSButton()
    private let progressBar = NSStackView()
    private let spinner = NSProgressIndicator()
    private let progressLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    var snapshot = PackageSnapshot()
    /// Result of the last Check for Updates (name → newest allowed version).
    public private(set) var updates: [String: STSemVer] = [:]
    private var checking: STPackageCancellation?
    /// The running change (Add, Remove, Update, Install), if any.
    public internal(set) var operation: PackageOperation?
    /// Replaces the "replace local changes?" alert (tests): gets the message, answers true to go on.
    public var forceConfirmation: ((String) -> Bool)?
    /// Errors are shown in an alert sheet unless this is false (tests read `message`).
    public var showsErrorAlerts = true

    /// Shows (or brings forward) the Packages window of a project.
    @discardableResult
    public static func show(for pw: ProjectWindowController, select name: String?) -> PackagesWindowController {
        let wc: PackagesWindowController
        if let open = byRoot[pw.project.root], open.window != nil, open.projectWindow != nil { wc = open } else {
            wc = PackagesWindowController(projectWindow: pw)
            byRoot[pw.project.root] = wc
            STalk.shared.adopt(wc)
        }
        wc.showWindow(nil)
        wc.refresh()
        if let n = name { wc.select(package: n) }
        return wc
    }

    init(projectWindow pw: ProjectWindowController) {
        projectWindow = pw
        root = pw.project.root
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Packages — " + (root as NSString).lastPathComponent
        window.minSize = NSSize(width: 620, height: 380)
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        build(window)
        if let pwWin = pw.window {
            window.setFrameTopLeftPoint(NSPoint(x: pwWin.frame.minX + 60, y: pwWin.frame.maxY - 60))
        } else {
            window.center()
        }
        NotificationCenter.default.addObserver(forName: ProjectWindowController.packagesMayHaveChanged, object: pw, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshSoon() }
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    public func windowWillClose(_ notification: Notification) {
        checking?.cancel()
        if Self.byRoot[root] === self { Self.byRoot[root] = nil }
    }

    // MARK: layout

    private func build(_ window: NSWindow) {
        func column(_ id: String, _ title: String, _ width: CGFloat) {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.minWidth = 50
            table.addTableColumn(c)
        }
        column("name", "Name", 150)
        column("version", "Version", 110)
        column("source", "Source", 290)
        column("status", "Status", 170)
        table.dataSource = self
        table.delegate = self
        table.usesAlternatingRowBackgroundColors = true
        table.allowsEmptySelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.style = .inset
        let tableScroll = NSScrollView()
        tableScroll.documentView = table
        tableScroll.hasVerticalScroller = true
        tableScroll.autohidesScrollers = true
        tableScroll.borderType = .noBorder

        func setup(_ b: NSButton, _ title: String, _ action: Selector, _ tip: String) {
            b.title = title
            b.bezelStyle = .rounded
            b.target = self
            b.action = action
            b.toolTip = tip
        }
        setup(addButton, "Add…", #selector(addPackage(_:)), "Add a package from a Git repository, a ZIP archive or a folder")
        setup(removeButton, "Remove", #selector(removePackage(_:)), "Remove the selected package from stalk.json and Packages/")
        setup(checkButton, "Check for Updates", #selector(checkForUpdates(_:)), "List the versions of the Git packages (uses the network)")
        setup(updateButton, "Update", #selector(updatePackage(_:)), "Move the selected package to the newest version its range allows")
        setup(updateAllButton, "Update All", #selector(updateAll(_:)), "Move every package to the newest version its range allows")
        setup(installButton, "Install", #selector(install(_:)), "Make Packages/ match stalk.json and stalk.lock")
        let buttons = NSStackView(views: [addButton, removeButton, NSView(), checkButton, updateButton, updateAllButton, installButton])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isIndeterminate = true
        progressLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        progressLabel.textColor = .secondaryLabelColor
        progressLabel.lineBreakMode = .byTruncatingTail
        let cancel = NSButton(title: "Cancel", target: self, action: #selector(cancelCheck(_:)))
        cancel.bezelStyle = .rounded
        cancel.controlSize = .small
        cancel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        for v in [spinner, progressLabel, NSView(), cancel] as [NSView] { progressBar.addArrangedSubview(v) }
        progressBar.orientation = .horizontal
        progressBar.spacing = 6
        progressBar.isHidden = true

        messageLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.isSelectable = true
        messageLabel.isHidden = true

        let top = NSStackView(views: [tableScroll, buttons, progressBar, messageLabel])
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 8
        top.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 10, right: 0)
        top.detachesHiddenViews = true
        for v in [buttons, progressBar, messageLabel] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.leadingAnchor.constraint(equalTo: top.leadingAnchor, constant: 14).isActive = true
            v.trailingAnchor.constraint(equalTo: top.trailingAnchor, constant: -14).isActive = true
        }
        tableScroll.translatesAutoresizingMaskIntoConstraints = false
        tableScroll.widthAnchor.constraint(equalTo: top.widthAnchor).isActive = true
        tableScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 120).isActive = true

        detail.isEditable = false
        detail.isSelectable = true
        detail.drawsBackground = true
        detail.backgroundColor = .textBackgroundColor
        detail.textContainerInset = NSSize(width: 10, height: 10)
        detail.isVerticallyResizable = true
        detail.isHorizontallyResizable = false
        detail.autoresizingMask = [.width]
        detail.textContainer?.widthTracksTextView = true
        let detailScroll = NSScrollView()
        detailScroll.documentView = detail
        detailScroll.hasVerticalScroller = true
        detailScroll.autohidesScrollers = true
        detailScroll.drawsBackground = true
        detail.frame = NSRect(x: 0, y: 0, width: 780, height: 180)
        detail.minSize = NSSize(width: 0, height: 0)
        detail.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)

        let split = NSSplitView()
        split.isVertical = false
        split.dividerStyle = .thin
        split.addArrangedSubview(top)
        split.addArrangedSubview(detailScroll)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
        let content = NSView(frame: window.contentLayoutRect)
        window.contentView = content
        split.frame = content.bounds
        split.autoresizingMask = [.width, .height]
        content.addSubview(split)
        split.layoutSubtreeIfNeeded()
        split.setPosition(content.bounds.height - 190, ofDividerAt: 0)
        detailScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 90).isActive = true
    }

    // MARK: state

    private var refreshPending = false

    func refreshSoon() {
        guard !refreshPending else { return }
        refreshPending = true
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.refreshPending = false; self?.refresh() } }
    }

    /// Re-reads stalk.json, stalk.lock and Packages/ (nothing is fetched).
    public func refresh() {
        let selected = selectedRow?.name
        snapshot = PackageSnapshot.read(root: root, updates: updates, interpreter: STalk.shared.interpreter)
        table.reloadData()
        if let n = selected, let i = snapshot.rows.firstIndex(where: { $0.name == n }) {
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        }
        updateControls()
        renderDetail()
    }

    public var rows: [PackageRow] { snapshot.rows }

    public var selectedRow: PackageRow? {
        let i = table.selectedRow
        return i >= 0 && i < snapshot.rows.count ? snapshot.rows[i] : nil
    }

    /// Selects a package by name. False if there is no such row.
    @discardableResult
    public func select(package name: String) -> Bool {
        guard let i = snapshot.rows.firstIndex(where: { $0.name == name }) else { return false }
        table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        table.scrollRowToVisible(i)
        return true
    }

    public var detailText: String { detail.string }

    /// The last message under the buttons (result of an operation or an error).
    public private(set) var message = ""

    var isBusy: Bool { operation != nil || checking != nil }

    func updateControls() {
        let busy = isBusy
        let r = selectedRow
        addButton.isEnabled = !busy
        removeButton.isEnabled = !busy && r?.isDirect == true
        updateButton.isEnabled = !busy && r != nil && (snapshot.lock?.packages[r!.name] != nil || r!.isDirect)
        updateAllButton.isEnabled = !busy && !(snapshot.manifest?.dependencies.isEmpty ?? true)
        installButton.isEnabled = !busy && !snapshot.problems.isEmpty
        installButton.toolTip = snapshot.problems.isEmpty ? "Packages/ matches stalk.json and stalk.lock"
            : "Make Packages/ match stalk.json and stalk.lock:\n" + snapshot.problems.joined(separator: "\n")
        checkButton.isEnabled = !busy && snapshot.lock?.packages.values.contains(where: { if case .git(_, nil) = $0.location { return true }; return false }) == true
    }

    /// Enabled state of the buttons by title (selftests).
    public var buttonStates: [String: Bool] {
        Dictionary(uniqueKeysWithValues: [addButton, removeButton, checkButton, updateButton, updateAllButton, installButton].map { ($0.title, $0.isEnabled) })
    }

    private func renderDetail() {
        detail.textStorage?.setAttributedString(PackageDetail.text(for: selectedRow, in: snapshot, projectName: (root as NSString).lastPathComponent))
    }

    /// Shows a result line under the buttons; errors also in an alert sheet.
    func report(_ text: String, error: Bool = false) {
        message = text
        messageLabel.stringValue = text
        messageLabel.textColor = error ? .systemRed : .secondaryLabelColor
        messageLabel.isHidden = text.isEmpty
        if error, showsErrorAlerts, let w = window, w.attachedSheet == nil {
            let a = NSAlert()
            a.alertStyle = .warning
            a.messageText = "The packages were not changed."
            a.informativeText = String(text.suffix(1500))
            a.beginSheetModal(for: w) { _ in }
        }
    }

    // MARK: actions

    /// Add… / Check for Updates (selftests and scripts).
    public func showAddSheet() { addPackage(nil) }
    public func startCheckForUpdates() { checkForUpdates(nil) }
    public func cancelCheckForUpdates() { cancelCheck(nil) }

    @objc func addPackage(_ sender: Any?) {
        guard let w = window, !isBusy else { return }
        let sheet = PackageAddSheet { [weak self] request in
            guard let self, let r = request else { return }
            self.run(.add(r))
        }
        addSheet = sheet
        w.beginSheet(sheet.window) { [weak self] _ in self?.addSheet = nil }
    }

    /// The open Add… sheet (selftests).
    public internal(set) var addSheet: PackageAddSheet?

    @objc func removePackage(_ sender: Any?) {
        guard let r = selectedRow, r.isDirect else { NSSound.beep(); return }
        run(.remove(r.name))
    }

    @objc func updatePackage(_ sender: Any?) {
        guard let r = selectedRow else { NSSound.beep(); return }
        run(.update([r.name]))
    }

    @objc func updateAll(_ sender: Any?) { run(.update([])) }

    @objc func install(_ sender: Any?) { run(.install) }

    /// Starts a change: asks before local changes in Packages/ are replaced, then fetches with a progress sheet.
    public func run(_ kind: PackageOperation.Kind) {
        guard !isBusy, window != nil else { NSSound.beep(); return }
        let replaced = foldersReplaced(by: kind)
        var force = false
        if !replaced.isEmpty {
            let text = "Replace local changes in Packages/?\n\n" + replaced.joined(separator: "\n")
            if let c = forceConfirmation { force = c(text) } else {
                let a = NSAlert()
                a.messageText = "Replace local changes in Packages/?"
                a.informativeText = replaced.joined(separator: "\n") + "\n\nThe folders are replaced by the versions in stalk.lock; the changes are lost."
                a.addButton(withTitle: "Replace")
                a.addButton(withTitle: "Cancel")
                force = a.runModal() == .alertFirstButtonReturn
            }
            guard force else { report("Nothing was changed."); return }
        }
        let op = PackageOperation(owner: self, kind: kind)
        operation = op
        report("")
        updateControls()
        op.start(force: force)
    }

    /// Folders the change would discard (the manager refuses them without `force`).
    func foldersReplaced(by kind: PackageOperation.Kind) -> [String] {
        let modified = snapshot.folders.map { $0.name }.filter(isModified)
        let unmanaged = snapshot.folders.map { $0.name }.filter { snapshot.lock?.packages[$0] == nil }
        var hit: [String]
        switch kind {
        case .install: hit = modified
        case .update(let names): hit = names.isEmpty ? modified : modified.filter(names.contains)
        case .remove(let n): hit = modified.filter { $0 == n }
        case .add: hit = []
        }
        var out = hit.map { "Packages/\($0) was modified locally." }
        out += unmanaged.map { "Packages/\($0) is not in stalk.lock." }
        return out
    }

    private func isModified(_ name: String) -> Bool {
        guard let e = snapshot.lock?.packages[name], let f = snapshot.folders.first(where: { $0.name == name }) else { return false }
        return (try? STPackageHash.of(directory: f.path)) != e.sha256
    }

    func operationEnded(_ op: PackageOperation) {
        if operation === op { operation = nil }
        refresh()
    }

    func makeManager(_ c: STPackageCancellation) -> STPackageManager {
        STPackageManager(root: root, fetcher: STalkPackagesUI.fetcherFactory?(c), cacheDirectory: STalkPackagesUI.cacheDirectory, cancellation: c)
    }

    // MARK: check for updates

    @objc func checkForUpdates(_ sender: Any?) {
        guard !isBusy else { return }
        let c = STPackageCancellation()
        checking = c
        let manager = makeManager(c)
        showProgress("Checking for updates…")
        manager.progress = { [weak self] s in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.progressLabel.stringValue = "Checking for updates: \(s)…" } }
        }
        updateControls()
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try manager.availableUpdates() }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.checkFinished(result, c) } }
        }
    }

    @objc func cancelCheck(_ sender: Any?) {
        checking?.cancel()
        progressLabel.stringValue = "Cancelling…"
    }

    /// True while Check for Updates runs (selftests).
    public var isCheckingForUpdates: Bool { checking != nil }
    /// The progress line shown while checking (selftests).
    public var progressText: String? { progressBar.isHidden ? nil : progressLabel.stringValue }

    private func showProgress(_ text: String) {
        progressLabel.stringValue = text
        progressBar.isHidden = false
        spinner.startAnimation(nil)
    }

    private func checkFinished(_ result: Result<[String: STSemVer], Error>, _ c: STPackageCancellation) {
        guard checking === c else { return }
        checking = nil
        spinner.stopAnimation(nil)
        progressBar.isHidden = true
        switch result {
        case .success(let u):
            updates = u
            refresh()
            report(u.isEmpty ? "All Git packages are at the newest version their ranges allow."
                   : "\(u.count) update\(u.count == 1 ? "" : "s") available: " + u.keys.sorted().map { "\($0) \(u[$0]!)" }.joined(separator: ", ") + ". Click Update to install.")
        case .failure(let e):
            refresh()
            if c.isCancelled { report("Check for Updates was cancelled.") } else { report("Could not check for updates: \(e)", error: true) }
        }
    }

    // MARK: table

    public func numberOfRows(in tableView: NSTableView) -> Int { snapshot.rows.count }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, row < snapshot.rows.count else { return nil }
        let r = snapshot.rows[row]
        let id = NSUserInterfaceItemIdentifier("cell-" + col.identifier.rawValue)
        let cell: NSTableCellView
        if let c = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingMiddle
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
        tf.font = .systemFont(ofSize: 12)
        tf.textColor = .labelColor
        switch col.identifier.rawValue {
        case "name":
            tf.stringValue = r.name + (r.isDirect ? "" : "  (dependency)")
            tf.font = .systemFont(ofSize: 12, weight: r.isDirect ? .semibold : .regular)
        case "version": tf.stringValue = r.version
        case "source":
            tf.stringValue = r.source
            tf.textColor = .secondaryLabelColor
        default:
            tf.stringValue = r.status
            tf.textColor = r.statusColor
        }
        tf.toolTip = tf.stringValue
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        updateControls()
        renderDetail()
    }
}
