import AppKit
import STalkCore

extension ProjectOutlineItem {
    /// Identity across outline rebuilds (expansion state).
    var key: String { "\(kind)|\(path)|\(title)" }
}

/// The Packages section of the outline, the banner over package files, the confirmation before a package file is
/// changed, and notices after package changes (STAGE7-PACKAGES-DESIGN 4.9).
extension ProjectWindowController {
    /// Posted (object: the window controller) when the outline was rebuilt: package files may have changed.
    public static let packagesMayHaveChanged = Notification.Name("STProjectPackagesMayHaveChanged")

    func refreshPackageStatuses() {
        let list = (try? STPackageCheck.statuses(root: project.root)) ?? []
        packageStatuses = Dictionary(list.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// "Greeting 1.0.0" (the locked version, else the package's own).
    public func packageTitle(_ name: String) -> String {
        let s = packageStatuses[name]
        let v = s?.entry?.version ?? s?.folder?.manifest?.version
            ?? STProjectLayout.packageFolders(root: project.root).0.first(where: { $0.name == name })?.manifest?.version
        return v.map { "\(name) \($0)" } ?? name
    }

    /// Short state text for the outline; nil when all is well.
    func packageStateNote(_ name: String) -> String? {
        switch packageStatuses[name]?.state {
        case .modified: return "modified locally"
        case .missing: return "missing"
        case .notInLock: return "not in stalk.lock"
        case .unused: return "not required"
        case .ok, nil: return nil
        }
    }

    func packagesSection() -> ProjectOutlineItem? {
        let folders = STProjectLayout.packageFolders(root: project.root).0
        let missing = packageStatuses.values.filter { $0.state == .missing }.map { $0.name }
        guard !folders.isEmpty || !missing.isEmpty else { return nil }
        let section = ProjectOutlineItem(kind: .section, title: "Packages",
                                         path: (project.root as NSString).appendingPathComponent(STProjectLayout.packagesFolder))
        section.packageName = ""
        var rows: [ProjectOutlineItem] = folders.map { f in
            let item = ProjectOutlineItem(kind: .package, title: packageTitle(f.name), path: f.path)
            item.note = packageStateNote(f.name)
            item.children = STProjectLayout.packageFiles(f).map { fileItem($0, title: String($0.dropFirst(f.path.count + 1))) }
                + packageDocuments(f.path).map { ProjectOutlineItem(kind: .document, title: String($0.dropFirst(f.path.count + 1)), path: $0) }
            mark(item, f.name)
            return item
        }
        for n in missing {
            let item = ProjectOutlineItem(kind: .package, title: packageTitle(n), path: (section.path as NSString).appendingPathComponent(n))
            item.note = packageStateNote(n)
            item.packageName = n
            rows.append(item)
        }
        section.children = rows.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        return section
    }

    private func mark(_ item: ProjectOutlineItem, _ name: String) {
        item.packageName = name
        for c in item.children { mark(c, name) }
    }

    private func packageDocuments(_ dir: String) -> [String] {
        let exts = Set(stalkDocumentExtensions)
        guard !exts.isEmpty, let en = FileManager.default.enumerator(atPath: dir) else { return [] }
        var found: [String] = []
        while let rel = en.nextObject() as? String {
            if rel.hasPrefix(".") || rel.contains("/.") { continue }
            if exts.contains((rel as NSString).pathExtension) { found.append((dir as NSString).appendingPathComponent(rel)) }
        }
        return found.sorted()
    }

    /// File rows of the outline, at any depth.
    var allFileItems: [ProjectOutlineItem] {
        func files(_ list: [ProjectOutlineItem]) -> [ProjectOutlineItem] {
            list.flatMap { $0.kind == .file ? [$0] : files($0.children) }
        }
        return files(items)
    }

    func expandAncestors(of target: ProjectOutlineItem) {
        func path(_ list: [ProjectOutlineItem]) -> [ProjectOutlineItem]? {
            for i in list {
                if i === target { return [] }
                if let p = path(i.children) { return [i] + p }
            }
            return nil
        }
        for a in path(items) ?? [] { outlineView.expandItem(a) }
    }

    func sectionCell(_ i: ProjectOutlineItem) -> NSView {
        let id = NSUserInterfaceItemIdentifier("section")
        if let c = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView {
            c.textField?.stringValue = i.title
            return c
        }
        let cell = NSTableCellView()
        cell.identifier = id
        let tf = NSTextField(labelWithString: i.title)
        tf.font = .systemFont(ofSize: 11, weight: .semibold)
        tf.textColor = .secondaryLabelColor
        tf.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(tf)
        cell.textField = tf
        NSLayoutConstraint.activate([
            tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    /// A package row: icon, "Name version" and its state (orange) when not ok.
    func packageCell(_ i: ProjectOutlineItem) -> NSView {
        let id = NSUserInterfaceItemIdentifier("package")
        let cell: NSTableCellView
        if let c = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let iv = NSImageView(), tf = NSTextField(labelWithString: ""), note = NSTextField(labelWithString: "")
            note.identifier = NSUserInterfaceItemIdentifier("note")
            tf.lineBreakMode = .byTruncatingTail
            note.lineBreakMode = .byTruncatingTail
            tf.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
            note.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            for v in [iv, tf, note] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
            cell.imageView = iv
            cell.textField = tf
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 14), iv.heightAnchor.constraint(equalToConstant: 14),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                note.leadingAnchor.constraint(equalTo: tf.trailingAnchor, constant: 6),
                note.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -2),
                note.firstBaselineAnchor.constraint(equalTo: tf.firstBaselineAnchor),
            ])
        }
        cell.textField?.stringValue = i.title
        cell.textField?.font = .systemFont(ofSize: 12, weight: .semibold)
        cell.textField?.textColor = .labelColor
        let note = cell.subviews.first { $0.identifier?.rawValue == "note" } as? NSTextField
        note?.stringValue = i.note ?? ""
        note?.font = .systemFont(ofSize: 11)
        note?.textColor = .systemOrange
        cell.imageView?.image = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: nil)
        cell.imageView?.contentTintColor = .systemBrown
        return cell
    }

    // MARK: banner and confirmation

    /// The banner text over the editor (nil when hidden; selftests).
    public var packageBannerText: String? { packageBanner.isHidden ? nil : packageBanner.text }

    func updatePackageBanner() {
        guard let f = currentFile, let name = STProjectLayout.packageName(ofFile: f, root: project.root) else {
            packageBanner.isHidden = true
            return
        }
        let modified = packageStatuses[name]?.state == .modified
        packageBanner.text = "\(packageTitle(name)) — a package file\(modified ? ", modified locally" : ""). Changes are lost when the package is updated."
        packageBanner.isHidden = false
    }

    /// Asks before a file of a package is changed (once: a package already modified locally is not asked about again).
    func confirmPackageEdit(_ path: String) -> Bool {
        guard let name = STProjectLayout.packageName(ofFile: path, root: project.root),
              packageStatuses[name]?.state != .modified else { return true }
        if let c = packageEditConfirmation { return c(path) }
        let a = NSAlert()
        a.messageText = "Change a file of the package \(name)?"
        a.informativeText = "\(relative(path)) belongs to \(packageTitle(name)). After the change the package is shown as modified locally, "
            + "and your changes are lost when the package is updated or installed again."
        a.addButton(withTitle: "Change Anyway")
        a.addButton(withTitle: "Cancel")
        return a.runModal() == .alertFirstButtonReturn
    }

    /// After files were removed by a tool (a package change): shows another file if the editor's file is gone
    /// and has no unsaved changes.
    public func showAnotherFileIfCurrentIsGone() {
        guard let cur = currentFile, !FileManager.default.fileExists(atPath: cur), !isDirty else { return }
        let files = project.files
        if let next = files.first(where: { ($0 as NSString).lastPathComponent != "main.st" }) ?? files.first {
            open(file: next, select: nil)
        } else {
            setEditorText("")
            clearCurrentFile()
        }
    }

    // MARK: notices

    /// Shows a notice above the editor (e.g. after a package change that needs a restart).
    public func showNotice(_ text: String) {
        noticeBanner.text = text
        noticeBanner.isHidden = false
    }

    /// The notice text (nil when hidden; selftests).
    public var noticeText: String? { noticeBanner.isHidden ? nil : noticeBanner.text }

    // MARK: locations

    /// Selects the token at a 1-based line and column of the file shown in the editor.
    public func select(line: Int, column: Int) {
        let src = SourceFile(name: "", text: editor.string)
        let r = tokenRange(at: src.utf16Offset(src.offset(line: line, column: max(column, 1))))
        editor.setSelectedRange(r)
        editor.scrollRangeToVisible(r)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(editor)
    }
}
