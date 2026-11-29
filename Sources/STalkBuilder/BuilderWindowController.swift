import AppKit
import STalkCore
import STalkKit
import STalkUI

/// Builder window (⌘R toggles test mode wherever the focus is).
final class BuilderWindow: NSWindow {
    weak var builder: BuilderWindowController?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.intersection([.command, .shift, .option, .control]) == .command, event.charactersIgnoringModifiers == "r" {
            MainActor.assumeIsolated { builder?.toggleTestMode() }
            return true
        }
        // Arrange and zoom keys work wherever the focus is (and without the IDE's menu bar).
        if MainActor.assumeIsolated({ builder?.performCommandKey(event) ?? false }) { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// One builder window per `.stui` uiDocument: palette and hierarchy (left), canvas (centre), inspector (right).
@MainActor
public final class BuilderWindowController: NSWindowController, NSWindowDelegate {
    public let uiDocument: BuilderDocument
    let canvas = CanvasView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    let palette = PaletteView(frame: NSRect(x: 0, y: 0, width: 220, height: 400))
    let hierarchy = HierarchyView(frame: NSRect(x: 0, y: 0, width: 220, height: 260))
    let inspector = InspectorView(frame: NSRect(x: 0, y: 0, width: 300, height: 600))
    private let statusLabel = NSTextField(labelWithString: "")
    private let fileLabel = NSTextField(labelWithString: "")
    private let testButton = NSButton(title: "Test", target: nil, action: nil)
    public private(set) var selection: [STUINode] = []
    /// Warnings of the last canvas build (unknown kinds, bad properties, missing classes).
    public private(set) var warnings: [String] = []
    /// The last message shown in the status line (errors of handler editing, test mode…).
    public internal(set) var lastMessage: String = ""
    /// The running test window, if test mode is on.
    public internal(set) var testUI: STUIInstance?
    var testCloseToken: NSObjectProtocol?
    /// The tab shown on the canvas for each TabView (TabView id → Tab id). View state, not part of the document.
    var shownTabs: [String: String] = [:]
    let zoomButton = NSButton(title: "100%", target: nil, action: nil)
    /// Repeated pastes of the same pasteboard contents into the same container cascade.
    var pasteState: (change: Int, target: String, step: Int) = (-1, "", 0)

    /// Builder windows that are open.
    public static var openBuilders: [BuilderWindowController] { STalk.shared.toolWindowControllers.compactMap { $0 as? BuilderWindowController } }

    // MARK: opening

    /// Opens a builder on a `.stui` file (a missing file becomes a new uiDocument saved there). An open builder for
    /// the same file is brought forward.
    @discardableResult
    public static func open(path: String) throws -> BuilderWindowController {
        let full = (STalk.shared.interpreter.absolutePathForTools(path) as NSString).standardizingPath
        if let b = openBuilders.first(where: { $0.uiDocument.path == full }) { b.showWindow(nil); return b }
        let doc: STUIDocument
        if FileManager.default.fileExists(atPath: full) { doc = try STUIDocument.load(path: full) } else {
            doc = STUIDocument.empty(title: ((full as NSString).lastPathComponent as NSString).deletingPathExtension)
        }
        let b = BuilderWindowController(uiDocument: BuilderDocument(doc, path: full))
        if !FileManager.default.fileExists(atPath: full) { b.uiDocument.markSaved() }
        STalk.shared.adopt(b)
        b.showWindow(nil)
        return b
    }

    /// Creates a new `.stui` file with an empty window and opens it.
    @discardableResult
    public static func newDocument(at path: String) throws -> BuilderWindowController {
        let doc = STUIDocument.empty(title: ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        try doc.save(path: path)
        return try open(path: path)
    }

    public init(uiDocument: BuilderDocument) {
        self.uiDocument = uiDocument
        let window = BuilderWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 780),
                                   styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.minSize = NSSize(width: 900, height: 520)
        super.init(window: window)
        window.builder = self
        window.delegate = self
        buildLayout(window)
        palette.onAdd = { [weak self] kind in self?.addFromPalette(kind) }
        hierarchy.controller = self
        inspector.controller = self
        canvas.overlay.controller = self
        uiDocument.onChange = { [weak self] change in self?.documentChanged(change) }
        uiDocument.contentSize = { [weak self] node in self?.canvas.contentView(of: node)?.bounds.size }
        window.center()
        rebuildAll()
        select([])
        updateTitle()
    }
    required init?(coder: NSCoder) { fatalError("not used") }

    private func buildLayout(_ window: NSWindow) {
        func button(_ title: String, _ symbol: String?, _ action: Selector, _ tip: String) -> NSButton {
            let b = NSButton(title: title, target: self, action: action)
            b.bezelStyle = .push
            b.controlSize = .small
            b.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            if let s = symbol { b.image = NSImage(systemSymbolName: s, accessibilityDescription: nil); b.imagePosition = .imageLeading }
            b.toolTip = tip
            return b
        }
        fileLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        fileLabel.textColor = .secondaryLabelColor
        fileLabel.lineBreakMode = .byTruncatingMiddle
        fileLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        testButton.target = self
        testButton.action = #selector(toggleTestModeAction(_:))
        testButton.bezelStyle = .push
        testButton.controlSize = .small
        testButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        testButton.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        testButton.imagePosition = .imageLeading
        testButton.toolTip = "Run the UI in a real window with its owner (⌘R)"
        let bar = NSStackView(views: [fileLabel, NSView(),
                                      button("Edit Handler", "chevron.left.forwardslash.chevron.right", #selector(editHandlerAction(_:)), "Create or open the handler method of the selection (double-click)"),
                                      button("Sync Outlets", "link", #selector(syncOutletsAction(_:)), "Add the outlets as instance variables of the owner class"),
                                      testButton,
                                      button("Save", "square.and.arrow.down", #selector(saveDocument(_:)), "Save the .stui file (⌘S)")])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)

        statusLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = NSStackView(views: [statusLabel, NSView()] + zoomControls())
        status.spacing = 2
        status.edgeInsets = NSEdgeInsets(top: 3, left: 10, bottom: 4, right: 10)

        func titled(_ title: String, _ content: NSView) -> NSView {
            let l = NSTextField(labelWithString: title)
            l.font = .systemFont(ofSize: 11, weight: .semibold)
            l.textColor = .secondaryLabelColor
            let v = NSView()
            for x in [l, content] { x.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(x) }
            NSLayoutConstraint.activate([
                l.topAnchor.constraint(equalTo: v.topAnchor, constant: 6), l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 10),
                content.topAnchor.constraint(equalTo: l.bottomAnchor, constant: 2), content.leadingAnchor.constraint(equalTo: v.leadingAnchor),
                content.trailingAnchor.constraint(equalTo: v.trailingAnchor), content.bottomAnchor.constraint(equalTo: v.bottomAnchor),
            ])
            return v
        }
        let left = NSSplitView()
        left.isVertical = false
        left.dividerStyle = .thin
        left.addArrangedSubview(titled("Components", palette))
        left.addArrangedSubview(titled("Hierarchy", hierarchy))

        let canvasScroll = NSScrollView()
        canvasScroll.documentView = canvas
        canvasScroll.hasVerticalScroller = true
        canvasScroll.hasHorizontalScroller = true
        canvasScroll.autohidesScrollers = true
        canvasScroll.backgroundColor = .underPageBackgroundColor
        canvasScroll.allowsMagnification = true
        canvasScroll.minMagnification = CanvasView.minZoom
        canvasScroll.maxMagnification = CanvasView.maxZoom
        canvas.autoresizingMask = []
        canvas.onZoom = { [weak self] in self?.zoomChanged() }

        let main = NSSplitView()
        main.isVertical = true
        main.dividerStyle = .thin
        main.addArrangedSubview(left)
        main.addArrangedSubview(canvasScroll)
        main.addArrangedSubview(titled("Inspector", inspector))
        main.setHoldingPriority(.defaultLow + 2, forSubviewAt: 0)
        main.setHoldingPriority(.defaultLow - 10, forSubviewAt: 1)
        main.setHoldingPriority(.defaultLow + 1, forSubviewAt: 2)

        let content = NSView(frame: window.contentLayoutRect)
        let sep1 = separator(), sep2 = separator()
        for v in [bar, sep1, main, sep2, status] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; content.addSubview(v) }
        for v in [bar, sep1, main, sep2, status] as [NSView] {
            v.leadingAnchor.constraint(equalTo: content.leadingAnchor).isActive = true
            v.trailingAnchor.constraint(equalTo: content.trailingAnchor).isActive = true
        }
        bar.setContentHuggingPriority(.required, for: .vertical)
        status.setContentHuggingPriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            sep1.topAnchor.constraint(equalTo: bar.bottomAnchor),
            main.topAnchor.constraint(equalTo: sep1.bottomAnchor),
            sep2.topAnchor.constraint(equalTo: main.bottomAnchor),
            status.topAnchor.constraint(equalTo: sep2.bottomAnchor),
            status.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            status.heightAnchor.constraint(equalToConstant: 22),
            bar.heightAnchor.constraint(equalToConstant: 34),
        ])
        window.contentView = content
        left.widthAnchor.constraint(greaterThanOrEqualToConstant: 180).isActive = true
        inspector.superview!.widthAnchor.constraint(greaterThanOrEqualToConstant: 280).isActive = true
        canvasScroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 360).isActive = true
        content.layoutSubtreeIfNeeded()
        main.setPosition(220, ofDividerAt: 0)
        main.setPosition(window.contentLayoutRect.width - 310, ofDividerAt: 1)
        left.setPosition(window.contentLayoutRect.height * 0.55, ofDividerAt: 0)
        window.initialFirstResponder = canvas.overlay
    }

    private func separator() -> NSView {
        let b = NSBox()
        b.boxType = .separator
        return b
    }

    // MARK: uiDocument changes

    var baseDirectory: String { uiDocument.path.map { ($0 as NSString).deletingLastPathComponent } ?? FileManager.default.currentDirectoryPath }
    public var defaultOwner: String { OwnerSource.defaultOwner(forFile: uiDocument.path ?? "Untitled.stui") }
    /// The live view of a node on the canvas.
    public func liveView(_ node: STUINode) -> NSView? { canvas.view(for: node) }
    /// The live view of a node by id.
    public func liveView(id: String) -> NSView? { uiDocument.doc.node(withID: id).flatMap { canvas.view(for: $0) } }
    /// A node's rectangle in overlay coordinates (where to click it), or nil when it is not visible.
    public func canvasRect(_ node: STUINode) -> NSRect? { canvas.rect(of: node) }
    /// The design overlay (selftests synthesize events on it).
    public var overlayView: NSView { canvas.overlay }
    public var paletteKinds: [String] { palette.listedKinds }
    public var paletteGroups: [String] { palette.groupTitles }
    public var outlineLines: [String] { hierarchy.lines }
    public func inspectorControl(_ name: String) -> NSView? { inspector.control(name) }
    /// The palette's outline view and the canvas's scroll view (selftests).
    public var paletteOutline: NSOutlineView { palette.outline }
    public var canvasScrollView: NSScrollView? { canvas.enclosingScrollView }
    /// The context menu of the canvas for the current selection.
    public func canvasContextMenu() -> NSMenu? { canvas.overlay.contextMenu() }
    /// The rubber band being dragged on the canvas (overlay coordinates), if any.
    public var marqueeRect: NSRect? { canvas.overlay.marqueeRect }
    /// The canvas root view (for snapshots and pixel checks).
    public var canvasRoot: NSView? { canvas.rootView }

    private func rebuildAll() {
        warnings = canvas.rebuild(uiDocument.doc, baseDirectory: baseDirectory)
        applyShownTabs()
        hierarchy.reload()
        updateStatus()
    }

    func documentChanged(_ change: BuilderDocument.Change) {
        switch change {
        case .structure:
            let alive = Set(uiDocument.root.allNodes.map { ObjectIdentifier($0) })
            selection = selection.filter { alive.contains(ObjectIdentifier($0)) }
            rebuildAll()
            inspector.show(selection)
        case .document:
            let ids = selection.map { $0.id }
            selection = ids.compactMap { uiDocument.doc.node(withID: $0) }.filter { !$0.isRoot || ids.count == 1 }
            rebuildAll()
            inspector.show(selection)
        case .property(let node, let name):
            applyProperty(node, name)
            inspector.refreshValues()
            hierarchy.outline.reloadItem(node)
        case .frames(let nodes):
            // Pins are constraints among siblings: rebuilt, like stacks.
            let pinned = nodes.contains { n in n.parent?.children.contains { $0.props["pins"] != nil } == true }
            if pinned || nodes.contains(where: { $0.isRoot || !$0.children.isEmpty || isInStack($0) }) {
                rebuildAll()
            } else {
                for n in nodes { placeLive(n) }
            }
            if inspector.isStale { inspector.show(selection) } else { inspector.refreshValues() }
        case .identity:
            hierarchy.reload()
            inspector.refreshValues()
            updateStatus()
        }
        canvas.overlay.needsDisplay = true
        updateTitle()
    }

    /// Applies one property to the live view (creation-time properties and window sizes rebuild the canvas).
    private func applyProperty(_ node: STUINode, _ name: String) {
        guard let comp = STUIRegistry.shared.component(node.kind), let p = comp.property(name), let v = canvas.view(for: node),
              !p.atCreation, !(node.isRoot && name == "size"), !isInStack(node), !(v is STUIPlaceholderView), !(v is NSStackView),
              !(node.kind == "ScrollView" && name == "contentSize") else {
            rebuildAll()
            return
        }
        let value = node.props[name].flatMap { p.type.accepts($0) ? $0 : nil } ?? p.defaultValue
        p.apply(v, value, STUIApplyContext(baseDirectory: baseDirectory, design: true))
        if node.isRoot { canvas.layoutDesign() }
    }

    private func placeLive(_ n: STUINode) {
        guard let v = canvas.view(for: n), let p = n.parent, let content = canvas.contentView(of: p), let f = n.frame else { return }
        v.frame = STUILayout.appKitFrame(f, in: content)
        v.autoresizingMask = STUILayout.mask(n.anchors, flipped: content.isFlipped)
    }

    func isInStack(_ n: STUINode) -> Bool { canvas.overlay.isInStack(n) }

    func documentChangedTitleOnly() { updateTitle() }

    private func updateTitle() {
        let name = uiDocument.path.map { ($0 as NSString).lastPathComponent } ?? "Untitled.stui"
        window?.title = "UI Builder — " + name + (testUI != nil ? " (testing)" : "")
        window?.isDocumentEdited = uiDocument.isDirty
        if let p = uiDocument.path { window?.representedURL = URL(fileURLWithPath: p) }
        fileLabel.stringValue = (uiDocument.path ?? "Untitled.stui") + "   owner: " + (uiDocument.doc.owner ?? "— (\(defaultOwner) when a handler is edited)")
        testButton.title = testUI != nil ? "Stop" : "Test"
        testButton.image = NSImage(systemSymbolName: testUI != nil ? "stop.fill" : "play.fill", accessibilityDescription: nil)
    }

    func updateStatus() {
        var parts: [String] = []
        if selection.count == 1, let n = selection.first {
            parts.append("\(n.id) (\(n.kind))")
        } else if selection.count > 1 { parts.append("\(selection.count) selected") }
        if !warnings.isEmpty { parts.append("⚠︎ \(warnings.count) warning(s): " + warnings.joined(separator: " · ")) }
        if !lastMessage.isEmpty { parts.append(lastMessage) }
        statusLabel.stringValue = parts.joined(separator: "   ")
        statusLabel.toolTip = (warnings + [lastMessage]).joined(separator: "\n")
    }

    /// Shows a message in the status line (and the Transcript for errors).
    func report(_ message: String, error: Bool = false) {
        lastMessage = message
        if error { STalk.shared.transcript.post("UI Builder: " + message + "\n", style: .error) }
        updateStatus()
    }

    // MARK: selection

    /// Selects nodes (empty: the window itself).
    public func select(_ nodes: [STUINode], fromOutline: Bool = false) {
        selection = nodes.isEmpty ? [uiDocument.root] : nodes
        if selection.count > 1 { selection.removeAll { $0.isRoot } }
        // Show the tab that contains a selected node.
        for n in selection {
            var x: STUINode? = n
            while let c = x {
                if c.kind == "Tab", let tabs = c.parent, let tv = canvas.view(for: tabs) as? NSTabView,
                   let item = tv.tabViewItems.first(where: { ($0.identifier as? String) == c.id }) {
                    shownTabs[tabs.id] = c.id
                    if tv.selectedTabViewItem !== item { tv.selectTabViewItem(item) }
                }
                x = c.parent
            }
        }
        canvas.overlay.needsDisplay = true
        if !fromOutline { hierarchy.syncSelection() }
        inspector.show(selection)
        updateStatus()
    }

    // MARK: editing commands

    /// Adds a component as the palette's double-click does: into the selected container (or the window), at a
    /// cascading position. Answers the new node.
    @discardableResult
    public func addFromPalette(_ kind: String) -> STUINode? {
        guard let comp = STUIRegistry.shared.component(kind) else { NSSound.beep(); return nil }
        var parent = uiDocument.root
        if selection.count == 1, let s = selection.first, STUIRegistry.shared.component(s.kind)?.accepts(child: kind) == true { parent = s }
        guard STUIRegistry.shared.component(parent.kind)?.accepts(child: kind) == true else { NSSound.beep(); return nil }
        // Below the lowest child (a simple flow that keeps new components visible and apart).
        let bottom = parent.children.compactMap { $0.frame?.maxY }.max()
        var origin = CGPoint(x: 20, y: bottom.map { (($0 + 12) / 4).rounded() * 4 } ?? 20)
        while parent.children.contains(where: { $0.frame?.origin == origin }) { origin.x += 16; origin.y += 16 }
        let n = uiDocument.add(kind, to: parent, frame: CGRect(origin: origin, size: comp.defaultSize))
        select([n])
        return n
    }

    /// Adds a component where it was dropped (overlay coordinates): into the container under the point.
    @discardableResult
    public func addComponent(_ kind: String, at point: NSPoint) -> STUINode? {
        guard let comp = STUIRegistry.shared.component(kind), let parent = canvas.overlay.dropContainer(at: point, kind: kind),
              let content = canvas.contentRect(of: parent) else { NSSound.beep(); return nil }
        let x = ((point.x - content.minX) / Snapper.grid).rounded() * Snapper.grid
        let y = ((point.y - content.minY) / Snapper.grid).rounded() * Snapper.grid
        let index = canvas.overlay.stackIndex(in: parent, at: point)
        let n = uiDocument.add(kind, to: parent, frame: CGRect(x: max(0, x), y: max(0, y), width: comp.defaultSize.width, height: comp.defaultSize.height), index: index)
        select([n])
        return n
    }

    func nudge(dx: CGFloat, dy: CGFloat) {
        let movable = selection.filter { !$0.isRoot && !isInStack($0) && $0.kind != "Tab" }
        guard !movable.isEmpty else { NSSound.beep(); return }
        uiDocument.setFrames(movable.map { ($0, canvas.overlay.modelFrame($0).offsetBy(dx: dx, dy: dy)) }, name: "Nudge")
    }

    public func deleteSelection(name: String = "Delete") {
        let victims = selection.filter { !$0.isRoot }
        guard !victims.isEmpty else { NSSound.beep(); return }
        let parent = victims.first?.parent
        uiDocument.delete(victims, name: name)
        select(parent.map { [$0] } ?? [])
    }

    /// Moves a node to another container or position (hierarchy drag).
    func move(_ node: STUINode, to parent: STUINode, index: Int?) {
        var frame: CGRect? = nil
        if node.parent !== parent { frame = CGRect(origin: CGPoint(x: 20, y: 20), size: node.frame?.size ?? canvas.overlay.modelFrame(node).size) }
        uiDocument.reparent([(node, frame)], to: parent, index: index)
        select([node])
    }

    // MARK: saving

    /// Saves the uiDocument (and syncs outlet slots of an existing owner class file). Answers false on failure.
    @discardableResult
    public func save() -> Bool {
        if uiDocument.path == nil {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = "Untitled.stui"
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            uiDocument.path = url.path
        }
        guard let path = uiDocument.path else { return false }
        do { try uiDocument.doc.save(path: path) } catch {
            report("could not save \(path): \(error.localizedDescription)", error: true)
            return false
        }
        uiDocument.markSaved()
        if uiDocument.doc.owner != nil { syncOutlets(quiet: true) }
        report("saved \((path as NSString).lastPathComponent)")
        updateTitle()
        return true
    }

    @objc public func saveDocument(_ sender: Any?) { save() }
    @objc func editHandlerAction(_ sender: Any?) {
        guard selection.count == 1, let n = selection.first, !n.isRoot else { report("select one component to edit its handler"); NSSound.beep(); return }
        editHandler(n)
    }
    @objc func syncOutletsAction(_ sender: Any?) { syncOutlets(quiet: false) }
    @objc func toggleTestModeAction(_ sender: Any?) { toggleTestMode() }

    @objc public func delete(_ sender: Any?) { deleteSelection() }
    @objc public func duplicate(_ sender: Any?) { duplicateSelection() }
    @objc public func arrangeAction(_ sender: Any?) {
        guard let id = (sender as? NSUserInterfaceItemIdentification)?.identifier?.rawValue, let c = ArrangeCommand(rawValue: id) else { return }
        arrange(c)
    }
    @objc public func zoomIn(_ sender: Any?) { setZoom(CanvasView.step(from: zoom, up: true)) }
    @objc public func zoomOut(_ sender: Any?) { setZoom(CanvasView.step(from: zoom, up: false)) }
    @objc public func zoomActualSize(_ sender: Any?) { setZoom(1) }

    // MARK: NSWindowDelegate

    public func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { uiDocument.undoManager }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard uiDocument.isDirty else { return true }
        let a = NSAlert()
        a.messageText = "Save changes to \(uiDocument.path.map { ($0 as NSString).lastPathComponent } ?? "Untitled.stui")?"
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Don't Save")
        switch a.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }

    public func windowWillClose(_ notification: Notification) {
        testUI?.close()
    }
}
