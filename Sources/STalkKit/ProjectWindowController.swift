import AppKit
import STalkCore

/// One row of the project outline: a file, a class (definition or extension) or a method.
@MainActor
public final class ProjectOutlineItem: NSObject {
    public enum Kind { case file, klass, method, document, section, package }
    public let kind: Kind
    public let title: String
    public let path: String
    /// Range in the file (UTF-16), for classes and methods.
    public let range: NSRange?
    public let selector: String?
    public let isClassSide: Bool
    public internal(set) var children: [ProjectOutlineItem] = []
    public internal(set) var hasError = false
    /// The package a row belongs to (rows of the Packages section).
    public internal(set) var packageName: String?
    /// Secondary text after the title (a package's state).
    public internal(set) var note: String?

    init(kind: Kind, title: String, path: String, range: NSRange? = nil, selector: String? = nil, isClassSide: Bool = false) {
        self.kind = kind; self.title = title; self.path = path; self.range = range; self.selector = selector; self.isClassSide = isClassSide
    }
}

/// Project editor: file / class / method outline, a code editor showing a whole file, Accept (⌘S: save and file in)
/// and an error pane. Reloads files changed on disk (the editor follows when it has no unsaved changes).
@MainActor
public final class ProjectWindowController: NSWindowController, NSWindowDelegate, NSOutlineViewDataSource, NSOutlineViewDelegate, CodeEvaluationHost {
    public let project: STProject
    public let editor: CodeTextView
    public let output: OutputView
    public let outlineView = NSOutlineView()
    private unowned let stalk: STalk
    private let fileLabel = NSTextField(labelWithString: "")
    /// Banner above the editor for files of a package (ProjectWindowController+Packages.swift).
    let packageBanner = BannerView(symbol: "shippingbox")
    /// Banner for things to do after a package change (e.g. classes that stay loaded after a removal).
    let noticeBanner = BannerView(symbol: "exclamationmark.triangle", dismissible: true)
    /// State of the project's packages, by name (refreshed with the outline).
    public internal(set) var packageStatuses: [String: STPackageStatus] = [:]
    /// Asks before an edit of a package file is accepted (tests); answers true to change the file.
    public var packageEditConfirmation: ((String) -> Bool)?
    public private(set) var items: [ProjectOutlineItem] = []
    public private(set) var currentFile: String?
    /// Unsaved editor text of files that are not shown at the moment.
    private var unsaved: [String: String] = [:]
    private var loadingText = false
    public private(set) var isDirty = false { didSet { window?.isDocumentEdited = isDirty } }
    /// The error of the last Accept (nil if it succeeded).
    public private(set) var lastAcceptError: STError?

    init(stalk: STalk, project: STProject) {
        self.stalk = stalk
        self.project = project
        let (editorScroll, ed) = CodeTextView.make(text: "")
        let (outScroll, out) = OutputView.make()
        editor = ed
        output = out
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Project — " + (project.root as NSString).lastPathComponent
        window.minSize = NSSize(width: 600, height: 380)
        super.init(window: window)
        window.delegate = self
        editor.host = self
        editor.codeName = "Project"

        // Sidebar outline.
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("outline"))
        col.title = "Files"
        outlineView.addTableColumn(col)
        outlineView.outlineTableColumn = col
        outlineView.headerView = nil
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.style = .sourceList
        outlineView.rowSizeStyle = .small
        outlineView.target = self
        outlineView.doubleAction = #selector(outlineDoubleClicked(_:))
        let sideScroll = NSScrollView()
        sideScroll.documentView = outlineView
        sideScroll.hasVerticalScroller = true
        sideScroll.autohidesScrollers = true
        sideScroll.drawsBackground = false

        // Top bar.
        func button(_ title: String, _ action: Selector) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .rounded
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            return b
        }
        fileLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        fileLabel.textColor = .secondaryLabelColor
        fileLabel.lineBreakMode = .byTruncatingMiddle
        let accept = button("Accept", #selector(saveDocument(_:)))
        accept.toolTip = "Save the file and file it in (⌘S)"
        let bar = NSStackView(views: [fileLabel, NSView(), button("Reload File", #selector(reloadFile(_:))),
                                      button("New Class…", #selector(newClass(_:))), accept])
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        fileLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let outHeader = NSTextField(labelWithString: "Errors and Transcript")
        outHeader.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        outHeader.textColor = .secondaryLabelColor
        let outBar = NSStackView(views: [outHeader, NSView(), button("Clear", #selector(clearOutput(_:)))])
        outBar.orientation = .horizontal
        outBar.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 6)
        let lower = NSStackView(views: [outBar, outScroll])
        lower.orientation = .vertical
        lower.spacing = 0
        for v in [outBar, outScroll] { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalTo: lower.widthAnchor).isActive = true }

        let editorSplit = NSSplitView()
        editorSplit.isVertical = false
        editorSplit.dividerStyle = .thin
        editorSplit.addArrangedSubview(editorScroll)
        editorSplit.addArrangedSubview(lower)
        editorSplit.setHoldingPriority(.defaultLow - 1, forSubviewAt: 0)

        packageBanner.isHidden = true
        noticeBanner.isHidden = true
        let right = NSStackView(views: [bar, noticeBanner, packageBanner, editorSplit])
        right.orientation = .vertical
        right.spacing = 0
        right.detachesHiddenViews = true
        for v in [bar, noticeBanner, packageBanner, editorSplit] { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalTo: right.widthAnchor).isActive = true }

        let main = NSSplitView()
        main.isVertical = true
        main.dividerStyle = .thin
        main.addArrangedSubview(sideScroll)
        main.addArrangedSubview(right)
        main.setHoldingPriority(.defaultLow + 1, forSubviewAt: 0)
        window.contentView = WindowBackgroundView(frame: window.contentLayoutRect)
        main.frame = window.contentLayoutRect
        main.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(main)
        main.setPosition(240, ofDividerAt: 0)
        editorSplit.frame = NSRect(x: 0, y: 0, width: 760, height: window.contentLayoutRect.height - 30)
        editorSplit.setPosition(window.contentLayoutRect.height * 0.70, ofDividerAt: 0)
        lower.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        sideScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true

        stalk.transcript.register(output)
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: editor, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.textChanged() }
        }
        project.onReload = { [weak self] path, error in MainActor.assumeIsolated { self?.fileReloaded(path, error) } }
        placeAtTopLeft(window)
        refreshOutline()
        if let first = project.files.first(where: { ($0 as NSString).lastPathComponent != "main.st" }) ?? project.files.first {
            open(file: first, select: nil)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    /// Loads every file of the project (errors go to the lower pane).
    public func loadProject() {
        let errors = project.load()
        if project.lastLoadTerminated {
            output.append("loading \(project.root) was stopped in the debugger" + (errors.isEmpty ? "" : " — \(errors.count) error(s) before") + "\n", style: .info)
        } else {
            output.append("loaded \(project.files.count) file(s) from \(project.root)" + (errors.isEmpty ? "" : " — \(errors.count) error(s)") + "\n",
                          style: errors.isEmpty ? .info : .error)
        }
        refreshOutline()
    }

    public func windowWillClose(_ notification: Notification) { project.stopWatching() }

    /// Replaces the "accept changes?" alert when closing (tests).
    public var closeConfirmation: ((String) -> STCloseChoice)?

    /// Files with editor text that has not been accepted.
    public var unsavedFiles: [String] {
        var files = Set(unsaved.keys)
        if isDirty, let c = currentFile { files.insert(c) }
        return files.sorted()
    }

    /// Asks before closing a project window with unaccepted edits (Accept / Don't Save / Cancel).
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        let files = unsavedFiles
        guard !files.isEmpty else { return true }
        let what = files.count == 1 ? relative(files[0]) : "\(files.count) files"
        switch CloseConfirmation.ask(message: "Accept changes to \(what)?", informative: "Accept saves and files them in. Your changes will be lost if you don't.",
                                     saveTitle: "Accept", override: closeConfirmation) {
        case .discard: return true
        case .cancel: return false
        case .save: return acceptAll()
        }
    }

    /// Accepts every file with unsaved editor text. False if a file could not be saved or filed in.
    @discardableResult
    public func acceptAll() -> Bool {
        var ok = true
        for (path, text) in unsaved where path != currentFile {
            guard confirmPackageEdit(path) else { ok = false; continue }
            do { try text.write(toFile: path, atomically: true, encoding: .utf8) } catch {
                output.append("could not save \(path): \(error.localizedDescription)\n", style: .error)
                ok = false
                continue
            }
            unsaved[path] = nil
            project.noteApplied(path, text: text)
            if let e = project.reload(path, report: false) { output.appendError(e); ok = false }
        }
        if isDirty { if accept() != nil || isDirty { ok = false } }
        refreshOutline()
        return ok
    }

    // MARK: placement

    private static var nextTopLeft = NSPoint.zero

    /// Project windows start at the top left of the screen (later ones cascade), so that the windows the
    /// project's own UI opens in the centre are not covered.
    private func placeAtTopLeft(_ window: NSWindow) {
        let others = NSApp.windows.contains { $0 !== window && $0.isVisible && $0.windowController is ProjectWindowController }
        if !others || Self.nextTopLeft == .zero, let vf = (NSScreen.main ?? window.screen)?.visibleFrame {
            Self.nextTopLeft = NSPoint(x: vf.minX + 16, y: vf.maxY - 16)
        }
        Self.nextTopLeft = window.cascadeTopLeft(from: Self.nextTopLeft)
    }

    // MARK: files

    /// Shows a file in the editor (keeping unsaved text of the previous one) and selects a range.
    public func open(file path: String, select range: NSRange?) {
        let full = (path as NSString).resolvingSymlinksInPath
        if full != currentFile {
            if let cur = currentFile, isDirty { unsaved[cur] = editor.string }
            let text = unsaved[full] ?? (try? String(contentsOfFile: full, encoding: .utf8)) ?? ""
            setEditorText(text)
            isDirty = unsaved[full] != nil
            currentFile = full
            fileLabel.stringValue = relative(full)
            window?.representedURL = URL(fileURLWithPath: full)
            updatePackageBanner()
        }
        if let r = range, NSMaxRange(r) <= (editor.string as NSString).length {
            editor.setSelectedRange(r)
            editor.scrollRangeToVisible(r)
        }
        window?.makeFirstResponder(editor)
    }

    func clearCurrentFile() {
        currentFile = nil
        fileLabel.stringValue = ""
        window?.representedURL = nil
        updatePackageBanner()
    }

    func setEditorText(_ text: String) {
        loadingText = true
        editor.string = text
        editor.highlightNow()
        editor.undoManager?.removeAllActions()
        loadingText = false
    }

    func relative(_ path: String) -> String {
        path.hasPrefix(project.root + "/") ? String(path.dropFirst(project.root.count + 1)) : path
    }

    private func textChanged() {
        guard !loadingText else { return }
        isDirty = true
    }

    /// Saves the editor's file and files it in (definitions only; see STProject). Errors are shown below
    /// with the offending position selected. Answers the error, if any.
    @discardableResult
    public func accept() -> STError? {
        guard let path = currentFile else { NSSound.beep(); return nil }
        guard confirmPackageEdit(path) else { return nil }
        let text = editor.string
        do { try text.write(toFile: path, atomically: true, encoding: .utf8) } catch {
            output.append("could not save \(path): \(error.localizedDescription)\n", style: .error)
            return nil
        }
        project.noteApplied(path, text: text)
        isDirty = false
        unsaved[path] = nil
        let err = project.reload(path, report: false)
        lastAcceptError = err
        if let e = err {
            show(e, file: path)
        } else if project.lastLoadTerminated {
            output.append("saved \(relative(path)); the reload was stopped in the debugger\n", style: .info)
        } else {
            output.append("accepted \(relative(path))\n", style: .info)
        }
        refreshOutline()
        return err
    }

    /// Shows an error and selects its position when it lies in the file shown in the editor.
    private func show(_ e: STError, file: String) {
        output.appendError(e)
        guard file == currentFile else { return }
        let src = SourceFile(name: "", text: editor.string)
        var offset: Int? = nil
        if let se = e as? STSyntaxError, se.line > 0, se.file == nil || (se.file! as NSString).resolvingSymlinksInPath == file {
            offset = src.offset(line: se.line, column: se.column)
        } else if let f = e.frames.first(where: { ($0.source.path.map { ($0 as NSString).resolvingSymlinksInPath }) == file }) {
            offset = f.offset
        }
        guard let o = offset else { return }
        let r = tokenRange(at: src.utf16Offset(o))
        editor.setSelectedRange(r)
        editor.scrollRangeToVisible(r)
    }

    func tokenRange(at u16: Int) -> NSRange {
        let ns = editor.string as NSString
        guard u16 < ns.length else { return NSRange(location: min(u16, ns.length), length: 0) }
        var end = u16
        func ch(_ i: Int) -> Unicode.Scalar? { i < ns.length ? UnicodeScalar(ns.character(at: i)) : nil }
        if let c = ch(end), CharacterSet.letters.contains(c) || c == "_" {
            while let c = ch(end), CharacterSet.alphanumerics.contains(c) || c == "_" { end += 1 }
            if ch(end) == ":" { end += 1 }
        } else {
            end += 1
        }
        return NSRange(location: u16, length: end - u16)
    }

    /// Called after the project reloaded a file (watcher or Accept).
    private func fileReloaded(_ path: String, _ error: STError?) {
        refreshOutline()
        guard path == currentFile, let disk = try? String(contentsOfFile: path, encoding: .utf8), disk != editor.string else { return }
        if isDirty {
            output.append("\(relative(path)) changed on disk; the editor keeps your unsaved changes\n", style: .warning)
            return
        }
        let sel = editor.selectedRange()
        setEditorText(disk)
        let len = (disk as NSString).length
        editor.setSelectedRange(NSRange(location: min(sel.location, len), length: 0))
        output.append("\(relative(path)) changed on disk; editor refreshed\n", style: .info)
    }

    // MARK: new class

    /// Creates `<Name>.st` from a template in the project directory, files it in and opens it.
    @discardableResult
    public func createClass(named name: String, superclass: String = "NSObject") -> String? {
        guard name.first?.isUppercase == true, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else {
            output.append("'\(name)' is not a valid class name (start with an uppercase letter; letters and digits only)\n", style: .error)
            return nil
        }
        let path = (project.root as NSString).appendingPathComponent(name + ".st")
        if FileManager.default.fileExists(atPath: path) {
            output.append("\(name).st already exists\n", style: .error)
            return nil
        }
        let text = """
        \(superclass) subclass: \(name) [
            "Describe \(name) here."
            | |

            init [
                super init.
                ^ self
            ]
        ]

        """
        do { try text.write(toFile: path, atomically: true, encoding: .utf8) } catch {
            output.append("could not create \(path): \(error.localizedDescription)\n", style: .error)
            return nil
        }
        project.noteApplied(path, text: text)
        if let e = project.reload(path, report: false) { show(e, file: path) }
        refreshOutline()
        open(file: path, select: nil)
        return path
    }

    // MARK: actions

    @objc public func saveDocument(_ sender: Any?) { accept() }

    @objc func reloadFile(_ sender: Any?) {
        guard let path = currentFile else { return }
        if isDirty {
            let a = NSAlert()
            a.messageText = "Discard unsaved changes to \(relative(path))?"
            a.addButton(withTitle: "Discard")
            a.addButton(withTitle: "Cancel")
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        unsaved[path] = nil
        isDirty = false
        setEditorText((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
        project.reload(path)
    }

    @objc func newClass(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "New Class"
        a.informativeText = "Creates <Name>.st in the project from a template."
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = "ClassName (or Superclass ClassName)"
        a.accessoryView = field
        a.addButton(withTitle: "Create")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let parts = field.stringValue.split(separator: " ").map(String.init)
        if parts.count == 2 { createClass(named: parts[1], superclass: parts[0]) } else if parts.count == 1 { createClass(named: parts[0]) }
    }

    @objc func clearOutput(_ sender: Any?) { output.clear() }

    @objc func outlineDoubleClicked(_ sender: Any?) {
        if let i = outlineView.item(atRow: outlineView.clickedRow) as? ProjectOutlineItem, i.kind == .package || i.kind == .section {
            stalk.packagesWindowOpener?(self, i.kind == .package ? i.packageName : nil)
            return
        }
        selectionChanged()
    }

    // MARK: CodeEvaluationHost (Do it / Print it in the project editor)

    public var evaluationReceiver: AnyObject? { nil }
    public func codeView(_ view: CodeTextView, didFail error: STError) { output.append(error.report + "\n", style: .error) }
    public func codeView(_ view: CodeTextView, inspect value: AnyObject?) { stalk.inspect(value) }

    // MARK: outline

    /// Rebuilds the outline from the files on disk (unsaved text of the current file is used for it).
    public func refreshOutline() {
        func keys(_ list: [ProjectOutlineItem]) -> [String] {
            list.flatMap { i in (outlineView.isItemExpanded(i) ? [i.key] : []) + keys(i.children) }
        }
        func allKeys(_ list: [ProjectOutlineItem]) -> [String] { list.flatMap { [$0.key] + allKeys($0.children) } }
        let first = items.isEmpty
        let expanded = Set(keys(items)), known = Set(allKeys(items))
        let selected = (outlineView.item(atRow: outlineView.selectedRow) as? ProjectOutlineItem).map { ($0.path, $0.title, $0.kind) }
        refreshPackageStatuses()
        let appFiles = project.files.filter { STProjectLayout.packageName(ofFile: $0, root: project.root) == nil }
        items = appFiles.map { fileItem($0) } + documentFiles().map { ProjectOutlineItem(kind: .document, title: relative($0), path: $0) }
        if let section = packagesSection() { items.append(section) }
        outlineView.reloadData()
        func expand(_ list: [ProjectOutlineItem]) {
            for i in list where !i.children.isEmpty {
                let byDefault = i.packageName == nil ? i.kind != .method : i.kind == .section || i.kind == .package || i.kind == .file
                if first ? byDefault : (expanded.contains(i.key) || (!known.contains(i.key) && byDefault)) {
                    outlineView.expandItem(i)
                }
                expand(i.children)
            }
        }
        expand(items)
        if let s = selected, let row = rowFor(path: s.0, title: s.1, kind: s.2) {
            loadingSelection = true
            outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            loadingSelection = false
        }
        updatePackageBanner()
        NotificationCenter.default.post(name: ProjectWindowController.packagesMayHaveChanged, object: self)
    }

    /// A file row with its classes and methods (parsed from the editor text for the current file).
    func fileItem(_ path: String, title: String? = nil) -> ProjectOutlineItem {
        let file = ProjectOutlineItem(kind: .file, title: title ?? relative(path), path: path)
        let text = path == currentFile ? editor.string : ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "")
        let (classes, error) = STOutline.parse(text, name: (path as NSString).lastPathComponent)
        file.hasError = error != nil
        file.children = classes.map { c in
            let title = c.isExtension ? "\(c.name)\(c.isClassExtension ? " class" : "") extend" : c.name
            let ci = ProjectOutlineItem(kind: .klass, title: title, path: path, range: c.range)
            ci.children = c.methods.map {
                ProjectOutlineItem(kind: .method, title: ($0.isClassSide && !c.isClassExtension ? "class " : "") + $0.selector, path: path,
                                   range: $0.range, selector: $0.selector, isClassSide: $0.isClassSide)
            }
            return ci
        }
        return file
    }
    private var loadingSelection = false

    var stalkDocumentExtensions: [String] { Array(stalk.documentOpeners.keys) }

    /// Non-source documents of the project that a registered opener handles (`.stui` → the UI builder).
    private func documentFiles() -> [String] {
        let exts = Set(stalk.documentOpeners.keys)
        guard !exts.isEmpty, let en = FileManager.default.enumerator(atPath: project.root) else { return [] }
        var found: [String] = []
        while let rel = en.nextObject() as? String {
            if rel.hasPrefix(".") || rel.contains("/.") || rel.hasPrefix(STProjectLayout.packagesFolder + "/") { continue }
            if exts.contains((rel as NSString).pathExtension) { found.append((project.root as NSString).appendingPathComponent(rel)) }
        }
        return found.sorted()
    }

    /// True if the editor holds unsaved text for a file (shown or not).
    public func hasUnsavedChanges(_ path: String) -> Bool {
        let full = (path as NSString).resolvingSymlinksInPath
        return unsaved[full] != nil || (full == currentFile && isDirty)
    }

    /// Re-reads a file changed by a tool (not by the editor): files it in and refreshes the editor and outline.
    @discardableResult
    public func fileChangedByTool(_ path: String) -> STError? {
        let full = (path as NSString).resolvingSymlinksInPath
        let text = (try? String(contentsOfFile: full, encoding: .utf8)) ?? ""
        project.noteApplied(full, text: text)
        let err = project.reload(full, report: false)
        if full == currentFile && !isDirty {
            let sel = editor.selectedRange()
            setEditorText(text)
            editor.setSelectedRange(NSRange(location: min(sel.location, (text as NSString).length), length: 0))
        }
        if let e = err { output.appendError(e) }
        refreshOutline()
        return err
    }

    private func rowFor(path: String, title: String, kind: ProjectOutlineItem.Kind) -> Int? {
        for r in 0..<outlineView.numberOfRows {
            if let i = outlineView.item(atRow: r) as? ProjectOutlineItem, i.path == path, i.title == title, i.kind == kind { return r }
        }
        return nil
    }

    /// Indented outline text (selftests): "File.st", "  Class", "    selector".
    public var outlineLines: [String] {
        func lines(_ list: [ProjectOutlineItem], _ indent: String) -> [String] {
            list.flatMap { i in [indent + i.title + (i.hasError ? " (syntax error)" : "") + (i.note.map { " (\($0))" } ?? "")] + lines(i.children, indent + "  ") }
        }
        return lines(items, "")
    }

    /// Selects a method in the outline (which shows and selects it in the editor). False if not found.
    @discardableResult
    public func selectMethod(_ selector: String, classSide: Bool = false, inFile file: String? = nil) -> Bool {
        for f in allFileItems where file == nil || (f.path as NSString).lastPathComponent == file {
            for c in f.children {
                if let m = c.children.first(where: { $0.selector == selector && $0.isClassSide == classSide }) {
                    expandAncestors(of: f); outlineView.expandItem(f); outlineView.expandItem(c)
                    let row = outlineView.row(forItem: m)
                    guard row >= 0 else { return false }
                    outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                    outlineView.scrollRowToVisible(row)
                    selectionChanged()
                    return true
                }
            }
        }
        return false
    }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? ProjectOutlineItem)?.children.count ?? items.count
    }
    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? ProjectOutlineItem)?.children[index] ?? items[index]
    }
    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? ProjectOutlineItem)?.children.isEmpty ?? true)
    }

    public func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let i = item as? ProjectOutlineItem else { return nil }
        if i.kind == .section { return sectionCell(i) }
        if i.kind == .package { return packageCell(i) }
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let c = outlineView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let iv = NSImageView()
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingTail
            for v in [iv, tf] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(v) }
            cell.imageView = iv
            cell.textField = tf
            NSLayoutConstraint.activate([
                iv.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                iv.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                iv.widthAnchor.constraint(equalToConstant: 14), iv.heightAnchor.constraint(equalToConstant: 14),
                tf.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let font: NSFont = i.kind == .method ? .monospacedSystemFont(ofSize: 11, weight: .regular)
            : .systemFont(ofSize: 12, weight: i.kind == .klass || i.kind == .package ? .semibold : .regular)
        cell.textField?.font = font
        cell.textField?.textColor = i.hasError ? .systemRed : .labelColor
        cell.textField?.stringValue = i.title + (i.hasError ? "  ⚠︎" : "")

        let symbol: String
        switch i.kind {
        case .file: symbol = "doc.text"
        case .klass: symbol = "cube"
        case .method: symbol = i.isClassSide ? "c.square" : "m.square"
        case .document: symbol = "macwindow"
        case .package: symbol = "shippingbox"
        case .section: symbol = "folder"
        }
        cell.imageView?.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        cell.imageView?.contentTintColor = i.kind == .klass ? .systemBrown : .secondaryLabelColor
        return cell
    }

    public func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as? ProjectOutlineItem)?.kind == .section
    }
    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? ProjectOutlineItem)?.kind != .section
    }

    public func outlineViewSelectionDidChange(_ notification: Notification) {
        if !loadingSelection { selectionChanged() }
    }

    private func selectionChanged() {
        guard let i = outlineView.item(atRow: outlineView.selectedRow) as? ProjectOutlineItem else { return }
        if i.kind == .document {
            stalk.documentOpeners[(i.path as NSString).pathExtension]?(i.path)
            return
        }
        if i.kind == .section || i.kind == .package { return }
        open(file: i.path, select: i.range)
    }
}
