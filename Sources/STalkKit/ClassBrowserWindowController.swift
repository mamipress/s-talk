import AppKit
import STalkCore

/// Class browser: frameworks, classes (searchable), instance/class methods (filterable) and a detail pane
/// with decoded signatures, properties, protocols and the superclass chain. Uses runtime functions only.
@MainActor
public final class ClassBrowserWindowController: NSWindowController, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let catalog = ClassCatalog()
    private unowned let stalk: STalk

    let imageTable = NSTableView()
    let classTable = NSTableView()
    let methodTable = NSTableView()
    public let classSearch = NSSearchField()
    public let methodFilter = NSSearchField()
    let sideControl = NSSegmentedControl(labels: ["Instance", "Class"], trackingMode: .selectOne, target: nil, action: nil)
    public let detail: NSTextView
    private let status = NSTextField(labelWithString: "Loading classes…")
    public let openButton = NSButton(title: "Open in Editor", target: nil, action: nil)
    private var registryObserver: NSObjectProtocol?
    private var reloadScheduled = false

    private var selectedImage: String?               // nil = all frameworks
    private var visibleClasses: [ClassCatalog.Entry] = []
    private(set) var selectedClass: Runtime.ClassRef?
    private var allMethods: [(selector: String, types: String)] = []
    private var visibleMethods: [(selector: String, types: String)] = []
    private var selectedMethod: (selector: String, types: String)?
    private var pendingSelection: Runtime.ClassRef?
    private var pendingMethod: (selector: String, classSide: Bool)?

    init(stalk: STalk) {
        self.stalk = stalk
        let (detailScroll, dv) = ClassBrowserWindowController.makeDetailView()
        detail = dv
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 680),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Class Browser"
        window.minSize = NSSize(width: 700, height: 420)
        super.init(window: window)

        let imagePane = pane(table: imageTable, title: "Frameworks", top: [])
        classSearch.placeholderString = "Search classes"
        classSearch.delegate = self
        classSearch.sendsSearchStringImmediately = true
        let classPane = pane(table: classTable, title: "Classes", top: [classSearch])
        sideControl.selectedSegment = 0
        sideControl.target = self
        sideControl.action = #selector(sideChanged(_:))
        sideControl.controlSize = .small
        methodFilter.placeholderString = "Filter methods"
        methodFilter.delegate = self
        methodFilter.sendsSearchStringImmediately = true
        let methodPane = pane(table: methodTable, title: "Methods", top: [sideControl, methodFilter])

        let lists = NSSplitView()
        lists.isVertical = true
        lists.dividerStyle = .thin
        for p in [imagePane, classPane, methodPane] { lists.addArrangedSubview(p) }

        status.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        status.textColor = .secondaryLabelColor
        openButton.target = self
        openButton.action = #selector(openInEditor(_:))
        openButton.bezelStyle = .rounded
        openButton.controlSize = .small
        openButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        openButton.isEnabled = false
        let statusBar = NSStackView(views: [status, NSView(), openButton])
        statusBar.orientation = .horizontal
        statusBar.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 8)
        let lower = NSStackView(views: [detailScroll, statusBar])
        lower.orientation = .vertical
        lower.spacing = 2
        lower.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 4, right: 0)
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.widthAnchor.constraint(equalTo: lower.widthAnchor).isActive = true
        statusBar.translatesAutoresizingMaskIntoConstraints = false
        statusBar.leadingAnchor.constraint(equalTo: lower.leadingAnchor, constant: 8).isActive = true
        statusBar.trailingAnchor.constraint(equalTo: lower.trailingAnchor).isActive = true
        methodTable.target = self
        methodTable.doubleAction = #selector(openInEditor(_:))

        let outer = NSSplitView()
        outer.isVertical = false
        outer.dividerStyle = .thin
        outer.addArrangedSubview(lists)
        outer.addArrangedSubview(lower)
        window.contentView = WindowBackgroundView(frame: window.contentLayoutRect)
        outer.frame = window.contentLayoutRect
        outer.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(outer)
        lists.frame = NSRect(x: 0, y: 0, width: outer.bounds.width, height: outer.bounds.height * 0.58)
        outer.setPosition(outer.bounds.height * 0.58, ofDividerAt: 0)
        lists.setPosition(210, ofDividerAt: 0)
        lists.setPosition(520, ofDividerAt: 1)
        window.center()

        catalog.load { [weak self] in
            MainActor.assumeIsolated { self?.catalogLoaded() }
        }
        // Classes defined or changed in Smalltalk while the browser is open.
        registryObserver = NotificationCenter.default.addObserver(forName: STClassRegistry.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.registryChanged() }
        }
    }

    private func registryChanged() {
        // Closed browsers (possibly still alive) must not keep re-reading the class list.
        guard catalog.isLoaded, !reloadScheduled, window?.isVisible == true else { return }
        reloadScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                self.reloadScheduled = false
                self.catalog.load { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self = self else { return }
                        self.imageTable.reloadData()
                        self.refreshClasses()
                        self.reloadMethods()
                    }
                }
            }
        }
    }

    // MARK: Smalltalk-defined classes and methods

    /// Smalltalk information of the selected class (Smalltalk-defined, or an ObjC class with extensions).
    public var selectedSmalltalkInfo: STClassInfo? { selectedClass.flatMap { STClassRegistry.shared.info(address: $0) } }

    /// The Smalltalk method behind the selected method row, if any.
    public var selectedSmalltalkMethod: STMethod? {
        guard let m = selectedMethod, let info = selectedSmalltalkInfo else { return nil }
        return info.method(m.selector, classSide: sideControl.selectedSegment == 1)
    }

    /// Row title of a class in the class list (Smalltalk classes are marked).
    public func classTitle(_ name: String) -> String? {
        guard let e = visibleClasses.first(where: { $0.name == name }) else { return nil }
        return title(for: e)
    }

    private func title(for e: ClassCatalog.Entry) -> String {
        guard let info = STClassRegistry.shared.info(address: e.ref) else { return e.name }
        return e.name + (info.isSmalltalkDefined ? "  ◆" : "  +")
    }

    /// Opens the project editor at the selected Smalltalk method (or the class's file).
    @discardableResult
    public func openSelectedInEditor() -> ProjectWindowController? {
        if let m = selectedSmalltalkMethod, let f = m.file { return stalk.openFile(f, select: m.utf16Range) }
        if let f = selectedSmalltalkInfo?.sourcePath { return stalk.openFile(f, select: nil) }
        return nil
    }

    @objc func openInEditor(_ sender: Any?) { if openSelectedInEditor() == nil { NSSound.beep() } }

    required init?(coder: NSCoder) { fatalError("not used") }

    private static func makeDetailView() -> (NSScrollView, NSTextView) {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        lm.addTextContainer(container)
        let tv = NSTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 200), textContainer: container)
        tv.isEditable = false
        tv.isSelectable = true
        tv.isRichText = true
        tv.textContainerInset = NSSize(width: 8, height: 8)
        tv.backgroundColor = .textBackgroundColor
        tv.isVerticallyResizable = true
        tv.autoresizingMask = [.width]
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        return (embedInScrollView(tv), tv)
    }

    private func pane(table: NSTableView, title: String, top: [NSView]) -> NSView {
        let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(title))
        col.title = title
        col.resizingMask = .autoresizingMask
        table.addTableColumn(col)
        table.dataSource = self
        table.delegate = self
        table.style = .fullWidth
        table.rowSizeStyle = .small
        table.usesAlternatingRowBackgroundColors = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.allowsEmptySelection = true
        let sv = NSScrollView()
        sv.documentView = table
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        let stack = NSStackView(views: top + [sv])
        stack.orientation = .vertical
        stack.spacing = 4
        stack.edgeInsets = NSEdgeInsets(top: top.isEmpty ? 0 : 6, left: top.isEmpty ? 0 : 6, bottom: 0, right: top.isEmpty ? 0 : 6)
        for v in top + [sv] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: v === sv ? 0 : -12).isActive = true
        }
        stack.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        return stack
    }

    // MARK: loading and selection

    public var isLoaded: Bool { catalog.isLoaded }

    private func catalogLoaded() {
        status.stringValue = "\(catalog.entries.count) classes in \(catalog.images.count) images"
        imageTable.reloadData()
        imageTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        refreshClasses()
        if let p = pendingSelection { pendingSelection = nil; select(classPointer: p) }
        if let m = pendingMethod { pendingMethod = nil; selectWhenLoaded(method: m.selector, classSide: m.classSide) }
    }

    func refreshClasses() {
        let base = selectedImage.flatMap { catalog.byImage[$0] } ?? catalog.entries
        let q = classSearch.stringValue.trimmingCharacters(in: .whitespaces)
        visibleClasses = q.isEmpty ? base : base.filter { $0.name.localizedCaseInsensitiveContains(q) }
        if !q.isEmpty {
            // Exact and prefix matches first.
            visibleClasses.sort { a, b in
                let ra = rank(a.name, q), rb = rank(b.name, q)
                return ra != rb ? ra < rb : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
        }
        classTable.reloadData()
        if let sel = selectedClass, let i = visibleClasses.firstIndex(where: { $0.ref == sel }) {
            classTable.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        }
    }

    private func rank(_ name: String, _ q: String) -> Int {
        if name.caseInsensitiveCompare(q) == .orderedSame { return 0 }
        if name.lowercased().hasPrefix(q.lowercased()) { return 1 }
        return 2
    }

    /// Selects a class (by raw class pointer), switching the framework list to "All" if needed.
    public func select(classPointer ref: UnsafeMutableRawPointer) {
        guard catalog.isLoaded else { pendingSelection = ref; return }
        if !visibleClasses.contains(where: { $0.ref == ref }) {
            selectedImage = nil
            classSearch.stringValue = ""
            imageTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            refreshClasses()
        }
        if let i = visibleClasses.firstIndex(where: { $0.ref == ref }) {
            classTable.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            classTable.scrollRowToVisible(i)
        }
        showClass(ref)
    }

    /// Selects a class by name. Returns false if there is no such class.
    @discardableResult
    public func select(className: String) -> Bool {
        guard let e = catalog.entries.first(where: { $0.name == className }) else { return false }
        select(classPointer: e.ref)
        return true
    }

    /// Types into the class search field.
    public func searchClasses(_ text: String) {
        classSearch.stringValue = text
        refreshClasses()
    }

    public var visibleClassNames: [String] { visibleClasses.map { $0.name } }
    public var visibleMethodSelectors: [String] { visibleMethods.map { $0.selector } }

    /// Shows class (true) or instance (false) methods.
    public func showClassSide(_ classSide: Bool) {
        sideControl.selectedSegment = classSide ? 1 : 0
        reloadMethods()
    }

    /// Shows the instance or class side and selects a method, now or once the class list has loaded.
    public func selectWhenLoaded(method selector: String, classSide: Bool) {
        guard catalog.isLoaded else { pendingMethod = (selector, classSide); return }
        showClassSide(classSide)
        select(method: selector)
    }

    @discardableResult
    public func select(method selector: String) -> Bool {
        guard let i = visibleMethods.firstIndex(where: { $0.selector == selector }) else { return false }
        methodTable.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        methodTable.scrollRowToVisible(i)
        selectedMethod = visibleMethods[i]
        renderDetail()
        return true
    }

    private func showClass(_ ref: Runtime.ClassRef) {
        selectedClass = ref
        selectedMethod = nil
        window?.title = "Class Browser — " + Runtime.name(ref)
        reloadMethods()
    }

    private func reloadMethods() {
        guard let c = selectedClass else { allMethods = []; visibleMethods = []; methodTable.reloadData(); renderDetail(); return }
        let target = sideControl.selectedSegment == 1 ? Runtime.metaclass(c) : c
        allMethods = target.map { Runtime.methods($0) } ?? []
        allMethods.sort { $0.selector < $1.selector }
        applyMethodFilter()
    }

    private func applyMethodFilter() {
        let q = methodFilter.stringValue.trimmingCharacters(in: .whitespaces)
        visibleMethods = q.isEmpty ? allMethods : allMethods.filter { $0.selector.localizedCaseInsensitiveContains(q) }
        methodTable.reloadData()
        if let m = selectedMethod, let i = visibleMethods.firstIndex(where: { $0.selector == m.selector }) {
            methodTable.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
        } else {
            selectedMethod = nil
        }
        renderDetail()
    }

    // MARK: detail

    public var detailText: String { detail.string }

    /// " (package Greeting)" / " (project Memo)" for a file of an open project, else "".
    private func origin(_ file: String) -> String {
        let full = (file as NSString).resolvingSymlinksInPath
        for pw in stalk.projectWindows where full.hasPrefix(pw.project.root + "/") {
            if let p = STProjectLayout.packageName(ofFile: full, root: pw.project.root) { return " (package \(p))" }
            return " (project \((pw.project.root as NSString).lastPathComponent))"
        }
        return ""
    }

    private func renderDetail() {
        let out = NSMutableAttributedString()
        let mono = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let monoBold = NSFont.monospacedSystemFont(ofSize: 12, weight: .semibold)
        let head = NSFont.systemFont(ofSize: 11, weight: .semibold)
        func add(_ s: String, _ f: NSFont = mono, _ c: NSColor = .labelColor) {
            out.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c]))
        }
        guard let c = selectedClass else {
            add(catalog.isLoaded ? "Select a class." : "Loading classes…", .systemFont(ofSize: 12), .secondaryLabelColor)
            detail.textStorage?.setAttributedString(out)
            return
        }
        let classSide = sideControl.selectedSegment == 1
        let stInfo = selectedSmalltalkInfo
        let stMethod = selectedSmalltalkMethod
        openButton.isEnabled = stMethod?.file != nil || (stMethod == nil && stInfo?.sourcePath != nil)
        if let sm = stMethod {
            add("Smalltalk method" + (sm.file.map { " — \(($0 as NSString).lastPathComponent):\(sm.line)" + origin($0) } ?? " (defined in a workspace)") + "\n", head, .systemBrown)
            add(sm.sourceText + "\n\n")
        }
        if let m = selectedMethod {
            add(TypeDecoder.methodSignature(selector: m.selector, types: m.types, classMethod: classSide) + "\n", monoBold)
            add("type encoding: " + m.types + "\n\n", .monospacedSystemFont(ofSize: 11, weight: .regular), .secondaryLabelColor)
        }
        let chain = Runtime.superclassChain(c).map { Runtime.name($0) }
        add("@interface " + chain[0] + (chain.count > 1 ? " : " + chain[1] : "") + "\n", monoBold)
        if let info = stInfo {
            if info.isSmalltalkDefined {
                add("defined in Smalltalk" + (info.sourcePath.map { " — " + $0 + origin($0) } ?? " (workspace)") + "\n", mono, .systemBrown)
                if let c = info.comment { add("\"" + c + "\"\n", mono, .secondaryLabelColor) }
                add("instance variables: " + (info.allSlotNames.isEmpty ? "(none)" : info.allSlotNames.joined(separator: " ")) + "\n", mono)
                if !info.classVariableNames.isEmpty { add("class variables: " + info.classVariableNames.joined(separator: " ") + "\n", mono) }
            }
            let sel = info.methods.map { ($0.isClassSide ? "+" : "-") + $0.selector }
            add("Smalltalk methods: " + (sel.isEmpty ? "(none)" : sel.joined(separator: " ")) + "\n", mono, .systemBrown)
        }
        add("superclass chain: " + chain.joined(separator: " → ") + "\n", mono, .secondaryLabelColor)
        add("image: " + (Runtime.image(c) ?? "(none: created at run time)") + "\n\n", mono, .secondaryLabelColor)

        var protos: [String] = []
        for k in Runtime.superclassChain(c) { protos += Runtime.protocols(k).filter { !protos.contains($0) } }
        add("PROTOCOLS\n", head, .secondaryLabelColor)
        protos.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        add(protos.isEmpty ? "  (none)\n\n" : "  " + protos.joined(separator: ", ") + "\n\n")

        add("PROPERTIES\n", head, .secondaryLabelColor)
        let props = Runtime.properties(c).sorted { $0.name < $1.name }
        if props.isEmpty { add("  (none declared by this class)\n") }
        for p in props { add("  " + TypeDecoder.propertyDeclaration(name: p.name, attributes: p.attributes) + "\n") }
        if let meta = Runtime.metaclass(c) {
            let cprops = Runtime.properties(meta).sorted { $0.name < $1.name }
            for p in cprops { add("  " + TypeDecoder.propertyDeclaration(name: p.name, attributes: p.attributes, classProperty: true) + "\n") }
        }
        add("\n\(allMethods.count) \(classSide ? "class" : "instance") methods defined by this class\n", .systemFont(ofSize: 11), .secondaryLabelColor)
        detail.textStorage?.setAttributedString(out)
        detail.scrollToBeginningOfDocument(nil)
    }

    // MARK: actions

    @objc func sideChanged(_ sender: Any?) { selectedMethod = nil; reloadMethods() }

    public func controlTextDidChange(_ obj: Notification) {
        if (obj.object as AnyObject?) === classSearch { refreshClasses() }
        if (obj.object as AnyObject?) === methodFilter { applyMethodFilter() }
    }

    @objc public func searchFieldDidEndSearching(_ sender: NSSearchField) {
        if sender === classSearch { refreshClasses() } else { applyMethodFilter() }
    }

    // MARK: tables

    public func numberOfRows(in tableView: NSTableView) -> Int {
        switch tableView {
        case imageTable: return catalog.isLoaded ? catalog.images.count + 1 : 0
        case classTable: return visibleClasses.count
        default: return visibleMethods.count
        }
    }

    public func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell: NSTableCellView
        if let c = tableView.makeView(withIdentifier: id, owner: self) as? NSTableCellView { cell = c } else {
            cell = NSTableCellView()
            cell.identifier = id
            let tf = NSTextField(labelWithString: "")
            tf.lineBreakMode = .byTruncatingMiddle
            tf.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            tf.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(tf)
            cell.textField = tf
            NSLayoutConstraint.activate([
                tf.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                tf.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                tf.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ])
        }
        let tf = cell.textField!
        tf.textColor = .labelColor
        switch tableView {
        case imageTable:
            if row == 0 { tf.stringValue = "All Frameworks (\(catalog.entries.count))" } else {
                let img = catalog.images[row - 1]
                tf.stringValue = "\(img) (\(catalog.byImage[img]?.count ?? 0))"
            }
        case classTable:
            tf.stringValue = title(for: visibleClasses[row])
        default:
            let m = visibleMethods[row]
            let isST = selectedSmalltalkInfo?.method(m.selector, classSide: sideControl.selectedSegment == 1) != nil
            tf.stringValue = m.selector + (isST ? "  ◆" : "")
            tf.textColor = isST ? .systemBrown : .labelColor
            tf.toolTip = TypeDecoder.methodSignature(selector: m.selector, types: m.types, classMethod: sideControl.selectedSegment == 1)
        }
        return cell
    }

    public func tableViewSelectionDidChange(_ notification: Notification) {
        guard let t = notification.object as? NSTableView else { return }
        switch t {
        case imageTable:
            let r = imageTable.selectedRow
            let img: String? = r <= 0 ? nil : catalog.images[r - 1]
            if img != selectedImage { selectedImage = img; refreshClasses() }
        case classTable:
            let r = classTable.selectedRow
            if r >= 0, visibleClasses[r].ref != selectedClass { showClass(visibleClasses[r].ref) }
        default:
            let r = methodTable.selectedRow
            selectedMethod = r >= 0 ? visibleMethods[r] : nil
            renderDetail()
        }
    }
}
