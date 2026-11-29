import AppKit
import STalkBuilder
import STalkCore
import STalkKit
import STalkUI

/// Stage 5 selftests of the UI builder: marquee, arrange, clipboard, tabs, zoom (layout: SelfTests+Layout2.swift).
@MainActor
extension SelfTests {
    static var builder2: [STSelfTest.Scenario] {
        [
            .init("builder-marquee", builderMarquee),
            .init("builder-arrange", builderArrange),
            .init("builder-clipboard", builderClipboard),
            .init("builder-tabs", builderTabs),
            .init("builder-zoom", builderZoom),
            .init("builder-protocol", builderProtocol),
            .init("layout-stack-fill", layoutStackFill),
            .init("layout-pins", layoutPins),
            .init("builder-pins", builderPins),
            .init("builder-polish", builderPolish),
        ]
    }

    /// Sends a key equivalent to the builder window as the application does (the canvas has the focus).
    @discardableResult
    static func commandKey(_ b: BuilderWindowController, _ chars: String, mods: NSEvent.ModifierFlags = .command) -> Bool {
        guard let w = b.window else { return false }
        w.makeFirstResponder(b.overlayView)
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: 0) else { return false }
        return w.performKeyEquivalent(with: e)
    }

    static func arrowChars(_ code: Int) -> String { String(UnicodeScalar(UInt16(code))!) }

    static func ids(_ nodes: [STUINode]) -> [String] { nodes.map { $0.id } }

    static func undoAll(_ d: BuilderDocument) -> Int {
        var steps = 0
        while d.undoManager.canUndo && steps < 200 { d.undoManager.undo(); steps += 1 }
        return steps
    }

    // MARK: marquee

    static func builderMarquee(_ t: STSelfTest) {
        guard let b = newBuilder(t, tempDir("marquee"), "Marquee.stui") else { return }
        let d = b.uiDocument
        let b1 = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 40, width: 96, height: 32))
        let b2 = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 96, width: 96, height: 32))
        let b3 = d.add("Button", to: d.root, frame: CGRect(x: 280, y: 40, width: 96, height: 32))
        let view = d.add("View", to: d.root, frame: CGRect(x: 200, y: 140, width: 240, height: 140))
        let c1 = d.add("Checkbox", to: view, frame: CGRect(x: 16, y: 16, width: 100, height: 18))
        let c2 = d.add("Checkbox", to: view, frame: CGRect(x: 16, y: 56, width: 100, height: 18))
        t.pump(0.1)
        guard let root = b.canvasRect(d.root) else { t.fail("no canvas"); return }
        func at(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: root.minX + x, y: root.minY + y) }
        let before = d.text
        // From empty space, across the two buttons on the left.
        mouse(b, .leftMouseDown, at(20, 20))
        mouse(b, .leftMouseDragged, at(60, 50))
        mouse(b, .leftMouseDragged, at(150, 110))
        t.check(b.marqueeRect.map { near($0, NSRect(x: root.minX + 20, y: root.minY + 20, width: 130, height: 90)) } == true, "a rubber band is shown while dragging", "\(String(describing: b.marqueeRect))")
        t.check(ids(b.selection) == ["button", "button2"], "the components it touches are selected while dragging", "\(ids(b.selection))")
        t.snapshot(b.window, "builder-marquee")
        mouse(b, .leftMouseUp, at(150, 110))
        t.check(ids(b.selection) == ["button", "button2"] && b.marqueeRect == nil, "selection stays after the mouse is released", "\(ids(b.selection))")
        // Shift adds.
        drag(b, from: at(260, 20), to: at(300, 60), mods: .shift)
        t.check(ids(b.selection) == ["button", "button2", "button3"], "shift-drag adds to the selection", "\(ids(b.selection))")
        // A rubber band that touches nothing selects the window; a container it touches is selected as a whole.
        drag(b, from: at(20, 200), to: at(60, 260))
        t.check(b.selection.count == 1 && b.selection.first?.isRoot == true, "an empty rubber band selects the window")
        drag(b, from: at(150, 250), to: at(230, 300))
        t.check(ids(b.selection) == ["view"], "touching a container selects the container (not its children)", "\(ids(b.selection))")
        // ⌘-drag inside a container selects its children.
        if let vr = b.canvasRect(view) {
            drag(b, from: NSPoint(x: vr.minX + 8, y: vr.minY + 8), to: NSPoint(x: vr.minX + 60, y: vr.minY + 40), mods: .command)
            t.check(ids(b.selection) == ["checkbox"], "⌘-drag inside a container selects the children it touches", "\(ids(b.selection))")
            drag(b, from: NSPoint(x: vr.minX + 8, y: vr.minY + 8), to: NSPoint(x: vr.maxX - 8, y: vr.maxY - 8), mods: .command)
            t.check(ids(b.selection) == ["checkbox", "checkbox2"], "…all of them", "\(ids(b.selection))")
            // Without ⌘ the same drag moves the container.
            drag(b, from: NSPoint(x: vr.minX + 30, y: vr.maxY - 12), to: NSPoint(x: vr.minX + 30 + 16, y: vr.maxY - 12))
            t.check(view.frame?.minX == 216 && c1.frame?.minX == 16, "a plain drag on a container still moves it", "\(view.frame ?? .zero)")
            d.undoManager.undo()
        }
        click(b, at(20, 300))
        t.check(b.selection.first?.isRoot == true, "a click on empty space selects the window")
        t.check(d.text == before, "selecting never changes the document")
        _ = (b1, b2, b3, c2)
    }

    // MARK: arrange

    static func builderArrange(_ t: STSelfTest) {
        guard let b = newBuilder(t, tempDir("arrange"), "Arrange.stui") else { return }
        let d = b.uiDocument
        let a = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 30, width: 80, height: 32))
        let c = d.add("Label", to: d.root, frame: CGRect(x: 70, y: 100, width: 120, height: 16))
        let e = d.add("TextField", to: d.root, frame: CGRect(x: 200, y: 220, width: 160, height: 22))
        t.pump(0.1)
        _ = (a, c, e)
        // Undo replaces the node objects: look them up by id each time.
        func n(_ id: String) -> STUINode { d.doc.node(withID: id) ?? d.root }
        func frames() -> [CGRect] { ["button", "label", "textField"].map { n($0).frame ?? .zero } }
        func selectAll3() { b.select([n("button"), n("label"), n("textField")]) }
        let original = d.text
        selectAll3()
        t.check(b.arrange(.alignLeft) && frames().allSatisfy { $0.minX == 40 }, "align left: to the leftmost edge", "\(frames())")
        let aligned = d.text
        d.undoManager.undo()
        t.check(d.text == original, "one undo step restores all of them", firstDifference(d.text, original))
        d.undoManager.redo()
        t.check(d.text == aligned, "redo")
        d.undoManager.undo()
        selectAll3()
        t.check(commandKey(b, arrowChars(NSRightArrowFunctionKey), mods: [.command, .control]) && frames().allSatisfy { $0.maxX == 360 }, "⌃⌘→ aligns right edges", "\(frames())")
        d.undoManager.undo()
        selectAll3()
        t.check(commandKey(b, "c", mods: [.command, .control]) && frames().allSatisfy { $0.midX == 200 }, "⌃⌘C aligns horizontal centres (centre of the selection)", "\(frames())")
        d.undoManager.undo()
        selectAll3()
        _ = b.arrange(.alignTop)
        t.check(frames().allSatisfy { $0.minY == 30 }, "align top", "\(frames())")
        d.undoManager.undo()
        selectAll3()
        _ = b.arrange(.alignBottom)
        t.check(frames().allSatisfy { $0.maxY == 242 }, "align bottom", "\(frames())")
        d.undoManager.undo()
        selectAll3()
        _ = b.arrange(.alignVerticalCenters)
        t.check(frames().allSatisfy { $0.midY == 136 }, "align vertical centres", "\(frames())")
        d.undoManager.undo()
        // Distribution: the outer items stay, the gaps become equal.
        selectAll3()
        t.check(commandKey(b, "v", mods: [.command, .control]), "⌃⌘V is handled")
        var f = frames()
        t.check(f[0].minY == 30 && f[2].maxY == 242 && f[1].minY - f[0].maxY == f[2].minY - f[1].maxY, "distribute vertically: equal gaps", "\(f)")
        d.undoManager.undo()
        selectAll3()
        _ = b.arrange(.distributeHorizontally)
        f = frames()
        t.check(f[0].minX == 40 && f[2].maxX == 360 && f[1].minX - f[0].maxX == f[2].minX - f[1].maxX, "distribute horizontally: equal gaps", "\(f)")
        d.undoManager.undo()
        // Same size: the item selected first is the model.
        b.select([n("textField"), n("button"), n("label")])
        t.check(commandKey(b, "w", mods: [.command, .control, .option]) && frames().allSatisfy { $0.width == 160 }, "⌃⌥⌘W: same width as the first selected", "\(frames())")
        _ = b.arrange(.sameHeight)
        t.check(frames().allSatisfy { $0.height == 22 } && frames().map { $0.minX } == [40, 70, 200], "same height; positions unchanged", "\(frames())")
        d.undoManager.undo(); d.undoManager.undo()
        t.check(d.text == original, "back to the original")
        // Too few items: refused, nothing recorded.
        b.select([n("button"), n("label")])
        t.check(!b.arrange(.distributeHorizontally) && d.text == original, "distribution needs three items")
        t.check(b.lastMessage.contains("at least 3"), "…and says so", b.lastMessage)
        // Inspector buttons of a multiple selection.
        selectAll3()
        t.check((b.inspectorControl("arrange.distributeVertically") as? NSButton)?.isEnabled == true, "the inspector offers arrange buttons")
        press(t, b, "arrange.alignTop")
        t.check(frames().allSatisfy { $0.minY == 30 }, "inspector button aligns", "\(frames())")
        t.snapshot(b.window, "builder-arrange")
        d.undoManager.undo()
        // Items in different containers align in canvas coordinates.
        let box = d.add("Box", to: d.root, frame: CGRect(x: 240, y: 20, width: 200, height: 120))
        let inner = d.add("Checkbox", to: box, frame: CGRect(x: 30, y: 30, width: 100, height: 18))
        t.pump(0.1)
        b.select([n("button"), inner])
        _ = b.arrange(.alignLeft)
        if let ra = b.canvasRect(n("button")), let ri = b.canvasRect(inner) {
            t.check(abs(ra.minX - ri.minX) <= 0.5, "items of different containers line up on the canvas", "\(ra.minX) \(ri.minX)")
        }
        // The Arrange menu of the IDE.
        let menu = NSApp.mainMenu?.items.first { $0.submenu?.title == "Arrange" }?.submenu
        let item = menu?.items.first { $0.identifier?.rawValue == "alignRight" }
        t.check(menu != nil && item?.keyEquivalent == arrowChars(NSRightArrowFunctionKey) && item?.keyEquivalentModifierMask == [.command, .control],
                "the main menu has Arrange ▸ Align Right Edges ⌃⌘→", "\(menu?.items.map { $0.title } ?? [])")
        selectAll3()
        if let item = item {
            t.check(b.validateMenuItem(item), "the item is enabled for a multiple selection")
            _ = NSApp.sendAction(item.action!, to: b, from: item)
            t.check(frames().allSatisfy { $0.maxX == frames()[0].maxX }, "the menu item's action aligns", "\(frames())")
            b.select([n("button")])
            t.check(!b.validateMenuItem(item), "…and disabled for a single one")
        }
        let view = NSApp.mainMenu?.items.first { $0.submenu?.title == "View" }?.submenu
        t.check(view?.items.contains { $0.title == "Zoom In" && $0.keyEquivalent == "+" } == true, "the main menu has View ▸ Zoom In ⌘+")
    }

    // MARK: copy and paste

    static func builderClipboard(_ t: STSelfTest) {
        let dir = tempDir("clip")
        guard let b = newBuilder(t, dir, "ClipA.stui") else { return }
        let d = b.uiDocument
        let button = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 40, width: 96, height: 32))
        d.setProperty(button, "title", .string("Copy me"))
        d.setOutlet(button, "copyButton")
        d.setHandler(button, event: "action", "copyClicked:")
        let box = d.add("Box", to: d.root, frame: CGRect(x: 200, y: 160, width: 220, height: 130))
        let label = d.add("Label", to: d.root, frame: CGRect(x: 400, y: 280, width: 60, height: 16))
        t.pump(0.1)
        _ = (box, label)
        // Undo replaces the node objects: look them up by id.
        func n(_ id: String) -> STUINode { d.doc.node(withID: id) ?? d.root }
        b.select([button])
        let base = d.text
        t.check(commandKey(b, "c"), "⌘C is handled by the canvas")
        t.check(NSPasteboard.general.string(forType: NSPasteboard.PasteboardType("com.mamipress.s-talk.stui.nodes"))?.contains("\"Copy me\"") == true
                && NSPasteboard.general.string(forType: .string)?.contains("\"kind\": \"Button\"") == true, "the pasteboard holds the nodes as JSON (also as text)")
        t.check(d.text == base && !d.undoManager.canRedo, "copying does not change the document")
        commandKey(b, "v")
        var copy = b.selection.first
        t.check(d.root.children.count == 4 && copy?.id == "button2" && copy?.parent?.isRoot == true, "⌘V pastes next to the original with a unique id", "\(ids(d.root.children))")
        t.check(copy?.frame == CGRect(x: 50, y: 50, width: 96, height: 32), "offset by 10 so that it is visible", "\(copy?.frame ?? .zero)")
        t.check(copy?.props["title"] == .string("Copy me") && copy?.outlet == nil && copy?.action == nil, "properties are copied; the renamed copy has no outlet or action")
        t.check(b.liveView(id: "button2") != nil && b.selection.count == 1, "the copy is on the canvas and selected")
        commandKey(b, "v")
        t.check(b.selection.first?.frame?.origin == CGPoint(x: 60, y: 60) && b.selection.first?.id == "button3", "a second paste cascades", "\(b.selection.first?.frame ?? .zero)")
        d.undoManager.undo(); d.undoManager.undo()
        t.check(d.text == base, "each paste is one undo step", firstDifference(d.text, base))
        // Into the selected container, moved into its visible area.
        b.select([n("box")])
        commandKey(b, "v")
        copy = b.selection.first
        t.check(copy?.parent === n("box") && copy?.frame == CGRect(x: 50, y: 50, width: 96, height: 32), "with a container selected the paste goes into it (cascade restarts)", "\(copy?.parent?.id ?? "-") \(copy?.frame ?? .zero)")
        if let c = copy, let r = b.canvasRect(c), let br = b.canvasRect(n("box")) { t.check(br.contains(r), "…inside the box on the canvas") }
        // A group keeps its arrangement; a component far outside the target is brought in.
        b.select([n("button"), n("label")])
        commandKey(b, "c")
        b.select([n("box")])
        commandKey(b, "v")
        let pasted = b.selection
        t.check(pasted.count == 2 && pasted.allSatisfy { $0.parent === n("box") }, "two components pasted into the box", "\(ids(pasted))")
        if pasted.count == 2, let f0 = pasted[0].frame, let f1 = pasted[1].frame {
            t.check(f1.minX - f0.minX == 360 && f1.minY - f0.minY == 240 && f0.origin == .zero, "their arrangement is kept; a group that does not fit starts at the container's corner", "\(f0) \(f1)")
        }
        d.undoManager.undo(); d.undoManager.undo()
        t.check(d.text == base, "undo")
        // Cut.
        b.select([n("label")])
        commandKey(b, "x")
        t.check(d.doc.node(withID: "label") == nil && d.undoManager.undoActionName == "Cut", "⌘X removes the selection (one step named Cut)", d.undoManager.undoActionName)
        commandKey(b, "v")
        t.check(d.doc.node(withID: "label")?.frame?.size == CGSize(width: 60, height: 16), "…and ⌘V brings it back with its id (no collision)")
        d.undoManager.undo(); d.undoManager.undo()
        t.check(d.text == base, "undo the paste and the cut")
        // Duplicate.
        b.select([n("button")])
        commandKey(b, "d")
        t.check(b.selection.first?.id == "button2" && b.selection.first?.frame?.origin == CGPoint(x: 50, y: 50), "⌘D duplicates")
        d.undoManager.undo()
        // Another builder window.
        b.select([n("button")])
        commandKey(b, "c")
        guard let b2 = newBuilder(t, dir, "ClipB.stui") else { return }
        commandKey(b2, "v")
        let other = b2.uiDocument.doc.node(withID: "button")
        t.check(other?.props["title"] == .string("Copy me") && other?.outlet == "copyButton" && other?.action == "copyClicked:",
                "pasted into another builder window with its id, outlet and action", "\(ids(b2.uiDocument.root.children))")
        t.check(b2.liveView(id: "button") != nil && b2.uiDocument.undoManager.canUndo, "live there, undoable there")
        t.snapshot(b2.window, "builder-clipboard")
        // The Edit menu's actions reach the canvas.
        b2.select(b2.uiDocument.root.children)
        t.check(b2.overlayView.tryToPerform(#selector(NSText.copy(_:)), with: nil) && b2.overlayView.tryToPerform(#selector(NSText.paste(_:)), with: nil)
                && b2.uiDocument.root.children.count == 2, "Edit ▸ Copy / Paste (copy: paste:) work on the canvas", "\(ids(b2.uiDocument.root.children))")
        // What a container does not accept is not pasted.
        let tabs = b2.addFromPalette("TabView")
        if let tab = tabs?.children.first {
            b2.select([tab])
            commandKey(b2, "c")
            b2.select([])
            let n = b2.uiDocument.root.allNodes.count
            commandKey(b2, "v")
            t.check(b2.uiDocument.root.allNodes.count == n, "a Tab cannot be pasted into a window", b2.lastMessage)
            b2.select([tabs!])
            commandKey(b2, "v")
            t.check(tabs?.children.count == 3, "…but into a TabView", "\(ids(tabs?.children ?? []))")
        }
    }

    // MARK: tabs

    static func builderTabs(_ t: STSelfTest) {
        guard let b = newBuilder(t, tempDir("tabs"), "Tabs.stui") else { return }
        let d = b.uiDocument
        guard let added = b.addFromPalette("TabView") else { t.fail("add TabView"); return }
        d.setFrames([(added, CGRect(x: 20, y: 20, width: 400, height: 260))])
        // Undo replaces the node objects: look the tab view up each time.
        var tv: STUINode { d.doc.node(withID: "tabView") ?? d.root }
        t.pump(0.1)
        b.select([tv])
        let base = d.text
        func titles() -> [String] { tv.children.map { $0.props["title"]?.string ?? "?" } }
        func live() -> NSTabView? { b.liveView(tv) as? NSTabView }
        func shown() -> String { (live()?.selectedTabViewItem?.identifier as? String) ?? "-" }
        t.check(b.inspectorControl("tabs.add") != nil && b.inspectorControl("tab.1.title") != nil, "the inspector of a TabView lists its tabs")
        press(t, b, "tabs.add")
        t.check(titles() == ["Tab 1", "Tab 2", "Tab 3"] && live()?.numberOfTabViewItems == 3, "Add Tab", "\(titles())")
        t.check(b.selection.first?.kind == "Tab" && shown() == b.selection.first?.id, "the new tab is selected and shown", shown())
        setField(t, b, "tab.2.title", "Advanced")
        t.check(titles() == ["Tab 1", "Tab 2", "Advanced"] && live()?.tabViewItem(at: 2).label == "Advanced", "rename in the list", "\(titles())")
        press(t, b, "tab.2.up")
        t.check(titles() == ["Tab 1", "Advanced", "Tab 2"] && live()?.tabViewItem(at: 1).label == "Advanced", "move left", "\(titles())")
        t.check(shown() == tv.children[1].id, "the moved tab is still the one shown", shown())
        // Components added while a tab is shown go into it, and the tab stays shown after the rebuild.
        let inTab = b.addFromPalette("Button")
        t.check(inTab?.parent === tv.children[1] && shown() == tv.children[1].id, "a component added to the shown tab; the tab stays in front", shown())
        // Show another tab with the radio button; clicking a tab label on the canvas selects that tab.
        b.select([tv])
        press(t, b, "tab.0.show")
        t.check(shown() == tv.children[0].id && b.selection.first === tv, "the list's radio button shows a tab without changing the selection", shown())
        if let l = live(), let r = b.canvasRect(tv) {
            // Tab labels are centred along the top edge: probe for the last tab's label.
            var hit: NSPoint?
            for x in stride(from: r.maxX - 4, to: r.midX, by: -4) {
                let p = NSPoint(x: x, y: r.minY + 12)
                if let item = l.tabViewItem(at: l.convert(p, from: b.overlayView)), (item.identifier as? String) == tv.children[2].id { hit = p; break }
            }
            if let p = hit {
                click(b, p)
                t.check(b.selection.first === tv.children[2] && shown() == tv.children[2].id, "clicking a tab's label on the canvas shows and selects it", shown())
            } else { t.fail("could not find the label of the third tab") }
        }
        t.snapshot(b.window, "builder-tabs")
        // Context menu.
        let menu = b.canvasContextMenu()
        let names = menu?.items.map { $0.title } ?? []
        t.check(names.contains("Add Tab") && names.contains("Delete Tab") && names.contains("Move Tab Left") && names.contains("Copy"), "context menu of a tab", "\(names)")
        t.check(menu?.items.first { $0.title == "Move Tab Right" }?.isEnabled == false && menu?.items.first { $0.title == "Move Tab Left" }?.isEnabled == true, "the last tab cannot move right")
        if let item = menu?.items.first(where: { $0.title == "Move Tab Left" }) { _ = NSApp.sendAction(item.action!, to: item.target, from: item) }
        t.check(titles() == ["Tab 1", "Tab 2", "Advanced"], "Move Tab Left from the menu", "\(titles())")
        // Delete (with its contents).
        b.select([tv])
        press(t, b, "tab.2.delete")
        t.check(titles() == ["Tab 1", "Tab 2"] && d.doc.node(withID: "button") == nil && live()?.numberOfTabViewItems == 2, "delete a tab and its contents", "\(titles())")
        d.undoManager.undo()
        t.check(titles() == ["Tab 1", "Tab 2", "Advanced"] && d.doc.node(withID: "button") != nil, "undo restores the tab and its contents")
        var steps = 0
        while d.text != base && d.undoManager.canUndo { d.undoManager.undo(); steps += 1 }
        t.check(d.text == base && steps == 5, "every tab edit is one undo step (add, rename, move, add button, move)", "\(steps)")
        // Saved order is the tab order of the loaded UI.
        while d.undoManager.canRedo { d.undoManager.redo() }
        if let ui = try? STUILoader.instantiate(d.doc.copy(), baseDirectory: tempDir("tabs-rt"), owner: nil, interpreter: nil), let rt = ui.viewAt("tabView") as? NSTabView {
            t.check(rt.tabViewItems.map { $0.label } == titles(), "the loaded UI has the same tabs in the same order", "\(rt.tabViewItems.map { $0.label })")
            ui.close()
        } else { t.fail("runtime load") }
    }

    // MARK: zoom

    static func builderZoom(_ t: STSelfTest) {
        guard let b = newBuilder(t, tempDir("zoom"), "Zoom.stui") else { return }
        let d = b.uiDocument
        let button = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 40, width: 96, height: 32))
        let label = d.add("Label", to: d.root, frame: CGRect(x: 240, y: 160, width: 100, height: 16))
        t.pump(0.1)
        t.check(b.zoom == 1, "starts at 100%")
        let r1 = b.canvasRect(button) ?? .zero
        let w1 = b.overlayView.convert(r1, to: nil)
        b.select([button])
        t.check(commandKey(b, "+", mods: [.command, .shift]) && b.zoom == 1.5, "⌘+ zooms in one step", "\(b.zoom)")
        t.check(commandKey(b, "=") && b.zoom == 2, "⌘= too (the same key without Shift)", "\(b.zoom)")
        t.pump(0.1)
        let r2 = b.canvasRect(button) ?? .zero
        let w2 = b.overlayView.convert(r2, to: nil)
        t.check(near(r1, r2) && abs(w2.width - w1.width * 2) < 1 && abs(w2.height - w1.height * 2) < 1, "the component is twice as large on screen (same canvas coordinates)", "\(w1) → \(w2)")
        t.check((b.liveView(button)?.frame.size ?? .zero) == CGSize(width: 96, height: 32), "the live view keeps its real size")
        if let vis = b.canvasScrollView?.documentVisibleRect { t.check(vis.contains(r2), "the selection is kept in view", "\(vis) \(r2)") }
        // Hit-testing, moving, snapping and resizing at 200%.
        click(b, center(b.canvasRect(label)))
        t.check(b.selection.first === label, "click selects at 200%")
        click(b, center(b.canvasRect(button)))
        let s = center(b.canvasRect(button))
        drag(b, from: s, to: NSPoint(x: s.x + 37, y: s.y + 21))
        t.check(button.frame == CGRect(x: 80, y: 64, width: 96, height: 32), "drag moves by the same canvas distance, snapped to the grid", "\(button.frame ?? .zero)")
        if let r = b.canvasRect(button) { drag(b, from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX + 30, y: r.maxY + 10)) }
        t.check(button.frame == CGRect(x: 80, y: 64, width: 128, height: 40), "the handle is where it is drawn; resize snaps", "\(button.frame ?? .zero)")
        // Guides: drag the label until its left edge is within reach of the button's left edge.
        if let r = b.canvasRect(label) {
            let from = center(r)
            mouse(b, .leftMouseDown, from)
            mouse(b, .leftMouseDragged, NSPoint(x: from.x - 80, y: from.y))
            mouse(b, .leftMouseDragged, NSPoint(x: from.x - 158, y: from.y))
            t.snapshot(b.window, "builder-zoom")
            mouse(b, .leftMouseUp, NSPoint(x: from.x - 158, y: from.y))
            t.check(label.frame?.minX == 80, "snaps to a sibling's edge (within 5 screen points = 2.5 canvas points at 200%)", "\(label.frame ?? .zero)")
        }
        guard let root = b.canvasRect(d.root) else { return }
        drag(b, from: NSPoint(x: root.minX + 10, y: root.minY + 10), to: NSPoint(x: root.minX + 300, y: root.minY + 200))
        t.check(ids(b.selection) == ["button", "label"], "rubber band at 200%", "\(ids(b.selection))")
        // Limits and reset.
        b.setZoom(100)
        t.check(b.zoom == 4, "400% is the maximum", "\(b.zoom)")
        t.check(commandKey(b, "0") && b.zoom == 1, "⌘0 is 100%", "\(b.zoom)")
        t.check(commandKey(b, "-") && b.zoom == 0.75 && commandKey(b, "-") && b.zoom == 0.5 && commandKey(b, "-") && b.zoom == 0.5, "⌘− steps down to 50%, the minimum", "\(b.zoom)")
        click(b, center(b.canvasRect(button)))
        t.check(b.selection.first === button, "click selects at 50%")
        t.snapshot(b.window, "builder-zoom-50")
        b.setZoom(1)
        t.check(b.canvasScrollView?.allowsMagnification == true, "pinch-zoom is enabled on the canvas")
        t.check(!d.text.contains("zoom"), "zoom is view state: not saved")
    }
}
