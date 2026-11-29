import AppKit
import STalkBuilder
import STalkCore
import STalkKit
import STalkSwiftUIX
import STalkUI

/// Counts actions of live controls (they must not fire in design mode).
final class FireCounter: NSObject {
    var count = 0
    @objc func fire(_ sender: Any?) { count += 1 }
}

@MainActor
extension SelfTests {
    static func builderAdd(_ t: STSelfTest) {
        let dir = tempDir("add")
        guard let b = newBuilder(t, dir, "AddTest.stui") else { return }
        t.check(b.paletteKinds.contains("Label") && b.paletteKinds.contains("TableView") && b.paletteKinds.contains("SearchBar"),
                "palette lists AppKit and SwiftUIX components", "\(b.paletteKinds)")
        t.check(b.paletteGroups.contains("Containers") && b.paletteGroups.contains("SwiftUIX"), "palette groups", "\(b.paletteGroups)")
        let l = b.addFromPalette("Label"), bt = b.addFromPalette("Button"), tf = b.addFromPalette("TextField")
        let root = b.uiDocument.root
        t.check(root.children.map { $0.kind } == ["Label", "Button", "TextField"], "model has the three components", "\(root.children.map { $0.kind })")
        t.check(root.children.map { $0.id } == ["label", "button", "textField"], "unique ids from the kinds")
        t.check((b.liveView(id: "label") as? NSTextField)?.stringValue == "Label" && (b.liveView(id: "button") as? NSButton)?.title == "Button"
                && b.liveView(id: "textField") is NSTextField, "live views exist on the canvas")
        t.check(Set([l, bt, tf].compactMap { $0?.frame.map { "\($0.origin)" } }).count == 3, "added at distinct (cascading) positions")
        t.check(b.outlineLines == ["window (Window)", "  label (Label)", "  button (Button)", "  textField (TextField)"], "hierarchy outline", "\(b.outlineLines)")
        t.check(b.selection.first === tf, "the new component is selected")
        t.check(b.uiDocument.isDirty, "document is edited")
        t.snapshot(b.window, "builder-add")
    }

    static func builderMouse(_ t: STSelfTest) {
        let dir = tempDir("mouse")
        guard let b = newBuilder(t, dir, "MouseTest.stui") else { return }
        let d = b.uiDocument
        let button = d.add("Button", to: d.root, frame: CGRect(x: 40, y: 40, width: 96, height: 32))
        let label = d.add("Label", to: d.root, frame: CGRect(x: 240, y: 160, width: 100, height: 16))
        t.pump(0.1)
        let counter = FireCounter()
        func hook() {
            if let live = b.liveView(button) as? NSButton { live.target = counter; live.action = #selector(FireCounter.fire(_:)) }
        }
        hook()
        click(b, center(b.canvasRect(button)))
        t.check(b.selection.count == 1 && b.selection.first === button, "click selects the button")
        // Drag by (37, 21): snapped to the 8-point grid → (80, 64).
        let start = center(b.canvasRect(button))
        drag(b, from: start, to: NSPoint(x: start.x + 37, y: start.y + 21))
        t.check(button.frame == CGRect(x: 80, y: 64, width: 96, height: 32), "drag moves by the delta, snapped to the grid", "\(button.frame ?? .zero)")
        if let v = b.liveView(button), let content = v.superview {
            t.check(near(v.frame, STUILayout.appKitFrame(button.frame!, in: content)), "live view follows the model", "\(v.frame)")
        }
        hook()
        // Resize with the bottom-right handle by (30, 10): right edge 206 → 208, bottom 106 → 104.
        if let r = b.canvasRect(button) {
            drag(b, from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX + 30, y: r.maxY + 10))
        }
        t.check(button.frame == CGRect(x: 80, y: 64, width: 128, height: 40), "handle drag resizes (snapped)", "\(button.frame ?? .zero)")
        hook()
        click(b, center(b.canvasRect(label)), mods: .shift)
        t.check(b.selection.count == 2, "shift-click extends the selection", "\(b.selection.map { $0.id })")
        t.snapshot(b.window, "builder-mouse")
        key(b, 124, mods: .shift)
        t.check(button.frame?.minX == 90 && label.frame?.minX == 250, "shift-→ nudges the selection by 10", "\(button.frame ?? .zero) \(label.frame ?? .zero)")
        key(b, 126)
        t.check(button.frame?.minY == 63 && label.frame?.minY == 159, "↑ nudges by 1")
        hook()
        click(b, center(b.canvasRect(button)))
        t.check(b.selection.count == 1 && b.selection.first === button, "plain click on a selected item selects only it")
        key(b, 51)
        t.check(d.root.children.count == 1 && d.root.children.first === label && b.liveView(id: "button") == nil, "delete removes the selection")
        t.check(b.selection.first?.isRoot == true, "selection falls back to the window")
        key(b, 51)
        t.check(d.root.children.count == 1, "delete with the window selected does nothing")
        click(b, NSPoint(x: 5, y: 5))
        t.check(counter.count == 0, "the live button never fired in design mode", "fired \(counter.count) times")
        // Double-click on an unsaved-free document is handled (no crash) even when the component has no events.
        click(b, center(b.canvasRect(label)), clicks: 2)
        t.check(NSApp.isRunning, "double-click on a label is harmless")
    }

    static func builderInspector(_ t: STSelfTest) {
        let dir = tempDir("insp")
        guard let b = newBuilder(t, dir, "Inspector.stui") else { return }
        guard let label = b.addFromPalette("Label"), let button = b.addFromPalette("Button") else { t.fail("could not add"); return }
        b.select([label])
        setField(t, b, "text", "Hello")
        t.check(label.props["text"] == .string("Hello") && (b.liveView(label) as? NSTextField)?.stringValue == "Hello", "text edited → model and live view")
        setField(t, b, "font.size", "20")
        t.check(label.props["font"]?["size"]?.number == 20 && (b.liveView(label) as? NSTextField)?.font?.pointSize == 20, "font size", "\(label.props["font"]?.brief ?? "-")")
        choose(t, b, "font.weight", "bold")
        t.check(label.props["font"]?["weight"]?.string == "bold", "font weight")
        setField(t, b, "textColor", "#FF0000")
        let c = (b.liveView(label) as? NSTextField)?.textColor?.usingColorSpace(.sRGB)
        t.check(label.props["textColor"] == .string("#FF0000") && (c?.redComponent ?? 0) > 0.9 && (c?.greenComponent ?? 1) < 0.1, "colour", "\(String(describing: c))")
        setField(t, b, "textColor", "systemBlueColor")
        t.check(label.props["textColor"] == .string("systemBlueColor"), "semantic colour name")
        setField(t, b, "x", "100")
        setField(t, b, "width", "150")
        t.check(label.frame?.minX == 100 && label.frame?.width == 150, "frame fields", "\(label.frame ?? .zero)")
        if let v = b.liveView(label), let content = v.superview { t.check(near(v.frame, STUILayout.appKitFrame(label.frame!, in: content)), "live frame follows") }
        press(t, b, "anchor.right")
        t.check(label.anchors == [.left, .top, .right] && b.liveView(label)?.autoresizingMask.contains(.width) == true, "anchor toggle", "\(label.props["anchors"]?.brief ?? "-")")
        press(t, b, "anchor.right")
        t.check(label.props["anchors"] == nil, "default anchors are not stored")
        b.select([button])
        setField(t, b, "title", "Go")
        press(t, b, "enabled")
        let live = b.liveView(button) as? NSButton
        t.check(button.props["title"] == .string("Go") && live?.title == "Go", "button title")
        t.check(button.props["enabled"] == .bool(false) && live?.isEnabled == false, "enabled checkbox")
        setField(t, b, "event.action", "go:")
        t.check(button.action == "go:", "action selector field")
        setField(t, b, "outlet", "goButton")
        t.check(button.outlet == "goButton", "outlet field")
        setField(t, b, "title", "Button")
        t.check(button.props["title"] == nil, "a value equal to the default is removed from the document")
        b.select([])
        setField(t, b, "title", "Inspector Test")
        setField(t, b, "size.width", "560")
        t.check(b.uiDocument.root.props["title"] == .string("Inspector Test") && (b.canvasRoot as? STUIRootView)?.title == "Inspector Test", "window title")
        t.check(b.canvasRoot?.frame.width == 560, "window size", "\(b.canvasRoot?.frame ?? .zero)")
        b.select([label])
        t.snapshot(b.window, "builder-inspector")
    }

    static func builderUndo(_ t: STSelfTest) {
        let dir = tempDir("undo")
        guard let b = newBuilder(t, dir, "Undo.stui") else { return }
        let d = b.uiDocument
        let original = d.text
        guard let button = b.addFromPalette("Button") else { t.fail("add"); return }
        let s = center(b.canvasRect(button))
        drag(b, from: s, to: NSPoint(x: s.x + 50, y: s.y + 30))
        if let r = b.canvasRect(button) { drag(b, from: NSPoint(x: r.maxX, y: r.maxY), to: NSPoint(x: r.maxX + 24, y: r.maxY + 8)) }
        b.select([button])
        setField(t, b, "title", "Undoable")
        guard let label = b.addFromPalette("Label") else { t.fail("add label"); return }
        b.select([label])
        press(t, b, "anchor.bottom")
        let box = b.addFromPalette("Box")
        b.select([label])
        key(b, 51)
        _ = box
        let final = d.text
        var steps = 0
        while d.undoManager.canUndo && steps < 50 { d.undoManager.undo(); steps += 1 }
        t.check(d.text == original, "undo all (\(steps) steps) → byte-identical to the original", firstDifference(d.text, original))
        t.check(d.root.children.isEmpty && b.canvasRoot?.subviews.isEmpty == true, "canvas is empty again")
        t.check(steps >= 7, "every edit was an undo step", "\(steps)")
        var redo = 0
        while d.undoManager.canRedo && redo < 50 { d.undoManager.redo(); redo += 1 }
        t.check(d.text == final, "redo all → the final document", firstDifference(d.text, final))
        t.check(b.liveView(id: "button").map { ($0 as? NSButton)?.title == "Undoable" } == true, "redone property is live")
        // Undo through the window (menu path) and beyond the beginning: no crash.
        for _ in 0..<(steps + 3) { _ = b.window?.firstResponder?.tryToPerform(Selector(("undo:")), with: nil) }
        t.check(NSApp.isRunning && d.text == original, "undo: through the responder chain, past the beginning")
    }

    static func builderContainer(_ t: STSelfTest) {
        let dir = tempDir("cont")
        guard let b = newBuilder(t, dir, "Containers.stui") else { return }
        let d = b.uiDocument
        guard let rootRect = b.canvasRect(d.root) else { t.fail("no canvas"); return }
        guard let stack = b.addComponent("StackView", at: NSPoint(x: rootRect.minX + 24, y: rootRect.minY + 24)),
              let box = b.addComponent("Box", at: NSPoint(x: rootRect.minX + 240, y: rootRect.minY + 24)) else { t.fail("drop containers"); return }
        t.check(d.root.children.count == 2, "stack and box dropped on the window")
        let sr = b.canvasRect(stack)!
        let btn = b.addComponent("Button", at: NSPoint(x: sr.midX, y: sr.midY))
        let lbl = b.addComponent("Label", at: NSPoint(x: sr.midX, y: sr.maxY - 6))
        t.check(stack.children.map { $0.kind } == ["Button", "Label"], "components dropped into the stack view", "\(stack.children.map { $0.kind })")
        if let sv = b.liveView(stack) as? NSStackView {
            t.check(sv.arrangedSubviews.count == 2, "live stack arranges two views")
            sv.layoutSubtreeIfNeeded()
            if sv.arrangedSubviews.count == 2 {
                // Alignment rectangles (push buttons draw inside insets of their frames).
                let v0 = sv.arrangedSubviews[0], v1 = sv.arrangedSubviews[1]
                let a = v0.alignmentRect(forFrame: v0.frame), c = v1.alignmentRect(forFrame: v1.frame)
                t.check(!a.intersects(c) && sv.bounds.insetBy(dx: -1, dy: -1).contains(a) && sv.bounds.insetBy(dx: -1, dy: -1).contains(c),
                        "stacked views are laid out without overlap", "\(a) \(c) in \(sv.bounds)")
            }
        } else { t.fail("stack live view") }
        let br = b.canvasRect(box)!
        let check = b.addComponent("Checkbox", at: NSPoint(x: br.minX + 30, y: br.minY + 40))
        t.check(box.children.first === check, "component dropped into the box")
        if let cv = check.flatMap({ b.liveView($0) }), let boxView = b.liveView(box) as? NSBox {
            t.check(cv.superview === boxView.contentView, "live checkbox is inside the box's content view")
        }
        t.snapshot(b.window, "builder-container")
        // Reparent by dragging the checkbox from the box into the stack.
        if let c = check, let cr = b.canvasRect(c), let sr2 = b.canvasRect(stack) {
            drag(b, from: center(cr), to: NSPoint(x: sr2.midX, y: sr2.maxY - 4))
        }
        t.check(box.children.isEmpty && stack.children.contains { $0 === check }, "drag reparents the checkbox into the stack", "\(stack.children.map { $0.id })")
        t.check(b.outlineLines.contains("    checkbox (Checkbox)") && b.outlineLines.firstIndex(of: "  stackView (StackView)")! < b.outlineLines.firstIndex(of: "    checkbox (Checkbox)")!,
                "outline shows the new parent", "\(b.outlineLines)")
        d.undoManager.undo()
        t.check(d.root.node(withID: "box")?.children.map { $0.kind } == ["Checkbox"], "undo restores the old parent")
        _ = (btn, lbl)
    }

    static func builderHandler(_ t: STSelfTest) {
        let dir = tempDir("handler")
        let uiPath = (dir as NSString).appendingPathComponent("Handler.stui")
        writeFile(uiPath, STUIDocument(root: STUINode(kind: "Window", id: "window", props: ["title": .string("Handler")], children: [
            STUINode(kind: "Label", id: "statusLabel", props: ["frame": .numbers([20, 20, 200, 20])], outlet: "statusLabel"),
            STUINode(kind: "Button", id: "goButton", props: ["frame": .numbers([20, 60, 100, 32]), "title": .string("Go")]),
        ])).text)
        STalk.shared.openProject(dir)
        guard let b = try? BuilderWindowController.open(path: uiPath) else { t.fail("open builder"); return }
        b.window?.makeKeyAndOrderFront(nil)
        t.pump(0.2)
        guard let go = b.uiDocument.doc.node(withID: "goButton") else { return }
        click(b, center(b.canvasRect(go)), clicks: 2)
        t.pump(0.3)
        let file = (dir as NSString).appendingPathComponent("HandlerController.st")
        let text = read(file)
        t.check(b.uiDocument.doc.owner == "HandlerController", "owner class name derived from the file name")
        t.check(go.action == "goButtonClicked:", "action selector derived from the id", go.action ?? "nil")
        t.check(text.contains("NSObject subclass: HandlerController [") && text.contains("goButtonClicked: sender [") && text.contains("| statusLabel |"),
                "owner class file created with the stub and the outlet slot", text)
        t.check(NSClassFromString("HandlerController") != nil, "the class was filed in")
        let pw = STalk.shared.projectWindows.first { $0.project.root == (dir as NSString).resolvingSymlinksInPath }
        let sel = pw.map { ($0.editor.string as NSString).substring(with: $0.editor.selectedRange()) } ?? ""
        t.check(pw?.currentFile?.hasSuffix("HandlerController.st") == true && sel.hasPrefix("goButtonClicked: sender"), "project editor shows the method selected", sel)
        if let pw = pw { t.snapshot(pw.window, "builder-handler-editor") }
        click(b, center(b.canvasRect(go)), clicks: 2)
        t.pump(0.2)
        t.check(read(file) == text, "a second double-click does not duplicate the stub")

        // A hand-written owner class keeps every byte except the inserted slot and stub.
        let hand = """
        "A hand-written owner"
        NSObject subclass: HandWritten [
        \t"tabs and comments"
        \t| alpha    beta |
        \tCount := 0.

        \texisting: x [ ^ x   * 2 ]   "trailing comment"
        \tother [
        \t\t"keep me"
        \t\t^ 'other'
        \t]
        ]

        HandWritten class extend [ make [ ^ self new ] ]

        """
        let handFile = (dir as NSString).appendingPathComponent("HandWritten.st")
        writeFile(handFile, hand)
        let otherPath = (dir as NSString).appendingPathComponent("Other.stui")
        writeFile(otherPath, STUIDocument(owner: "HandWritten", root: STUINode(kind: "Window", id: "window", children: [
            STUINode(kind: "Label", id: "info", props: ["frame": .numbers([20, 20, 200, 20])], outlet: "info"),
            STUINode(kind: "Button", id: "okButton", props: ["frame": .numbers([20, 60, 100, 32])]),
        ])).text)
        guard let b2 = try? BuilderWindowController.open(path: otherPath), let ok = b2.uiDocument.doc.node(withID: "okButton") else { t.fail("open Other.stui"); return }
        let r = b2.editHandler(ok)
        let expected = hand.replacingOccurrences(of: "| alpha    beta |", with: "| alpha    beta info |")
            .replacingOccurrences(of: "\t]\n]\n\nHandWritten class", with: "\t]\n\n    okButtonClicked: sender [\n        \"Action of okButton (Button) in Other.stui.\"\n    ]\n]\n\nHandWritten class")
        t.check(r?.insertedMethod == true && r?.addedSlots == ["info"], "stub and slot reported")
        t.check(read(handFile) == expected, "hand-written file preserved byte for byte except the insertions", firstDifference(read(handFile), expected))

        // A file that does not parse is not edited.
        let broken = "NSObject subclass: Broken [\n    foo [ ^ 1 ]\n"
        let brokenFile = (dir as NSString).appendingPathComponent("Broken.st")
        writeFile(brokenFile, broken)
        let bp = (dir as NSString).appendingPathComponent("Broken.stui")
        writeFile(bp, STUIDocument(owner: "Broken", root: STUINode(kind: "Window", id: "window", children: [
            STUINode(kind: "Button", id: "b", props: ["frame": .numbers([20, 20, 100, 32])])])).text)
        if let b3 = try? BuilderWindowController.open(path: bp), let n = b3.uiDocument.doc.node(withID: "b") {
            // Broken.st is not found as defining Broken (it does not parse), so a sibling file would be created: make the
            // direct file name the broken one to check the refusal.
            let r3 = b3.editHandler(n)
            t.check(r3 == nil && read(brokenFile) == broken && b3.lastMessage.contains("does not parse"), "an unparsable class file is reported, not edited", b3.lastMessage)
        }
    }

    static func builderTestMode(_ t: STSelfTest) {
        let dir = tempDir("testmode")
        let uiPath = (dir as NSString).appendingPathComponent("TestMode.stui")
        writeFile(uiPath, STUIDocument(root: STUINode(kind: "Window", id: "window", props: ["title": .string("Test Mode"), "size": .numbers([320, 140])], children: [
            STUINode(kind: "Label", id: "resultLabel", props: ["frame": .numbers([20, 20, 280, 20]), "text": .string("before")], outlet: "resultLabel"),
            STUINode(kind: "Button", id: "pressButton", props: ["frame": .numbers([20, 60, 120, 32]), "title": .string("Press")]),
        ])).text)
        STalk.shared.openProject(dir)
        guard let b = try? BuilderWindowController.open(path: uiPath), let press = b.uiDocument.doc.node(withID: "pressButton") else { t.fail("open"); return }
        guard let r = b.editHandler(press) else { t.fail("editHandler failed: \(b.lastMessage)"); return }
        let pw = r.projectWindow
        let stubComment = "\"Action of pressButton (Button) in TestMode.stui.\""
        t.check(pw.editor.string.contains(stubComment), "stub in the editor")
        pw.editor.string = pw.editor.string.replacingOccurrences(of: stubComment, with: "resultLabel setStringValue: 'pressed by Smalltalk'")
        let err = pw.accept()
        t.check(err == nil, "Accept the implemented handler", err?.report ?? "")
        let docText = b.uiDocument.text
        guard let ui = b.enterTestMode() else { t.fail("test mode: \(b.lastMessage)"); return }
        t.pump(0.2)
        t.check(b.testUI === ui && ui.window.isVisible, "test window is open")
        t.check(ui.warnings.isEmpty, "no warnings in test mode", ui.warnings.joined(separator: "; "))
        (ui.at("pressButton") as? NSButton)?.performClick(nil)
        t.check((ui.at("resultLabel") as? NSTextField)?.stringValue == "pressed by Smalltalk", "clicking in the test window runs the Smalltalk method",
                (ui.at("resultLabel") as? NSTextField)?.stringValue ?? "nil")
        t.check((b.liveView(id: "resultLabel") as? NSTextField)?.stringValue == "before", "the builder canvas is unaffected")
        t.snapshot(ui.window, "builder-test-mode")
        b.exitTestMode()
        t.pump(0.2)
        t.check(b.testUI == nil, "closing the test window ends test mode")
        t.check(b.uiDocument.text == docText, "builder document unchanged by test mode")
        // ⌘R toggles test mode from the builder window.
        if let w = b.window, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: w.windowNumber, context: nil, characters: "r", charactersIgnoringModifiers: "r", isARepeat: false, keyCode: 15) {
            _ = w.performKeyEquivalent(with: e)
            t.pump(0.2)
            t.check(b.testUI != nil, "⌘R enters test mode")
            b.exitTestMode()
            t.pump(0.1)
        }
    }

    static func builderSaveLoad(_ t: STSelfTest) {
        let dir = tempDir("saveload")
        guard let b = newBuilder(t, dir, "SaveLoad.stui") else { return }
        let d = b.uiDocument
        if let l = b.addFromPalette("Label") { d.setProperty(l, "text", .string("Saved label")) }
        b.select([])
        if let s = b.addFromPalette("StackView") { b.select([s]); _ = b.addFromPalette("Button"); _ = b.addFromPalette("Checkbox") }
        b.select([])
        _ = b.addFromPalette("SearchBar")
        _ = b.addFromPalette("Slider")
        t.check(b.save(), "saved")
        let path = d.path!
        let text = read(path)
        t.check(text == d.text && !d.isDirty, "file equals the document")
        var frames: [String: NSRect] = [:]
        b.window?.layoutIfNeeded()
        t.pump(0.2)
        for n in d.root.allNodes { if let v = b.liveView(n), let root = b.canvasRoot { frames[n.id] = v.convert(v.bounds, to: root) } }
        let lines = b.outlineLines
        b.close()
        t.pump(0.2)
        guard let b2 = try? BuilderWindowController.open(path: path) else { t.fail("reopen"); return }
        b2.window?.setFrame(b.window!.frame, display: true)
        b2.window?.layoutIfNeeded()
        t.pump(0.2)
        t.check(b2 !== b, "a new builder window")
        t.check(b2.uiDocument.text == text && b2.uiDocument.doc == d.doc, "model identical after reopening")
        t.check(b2.outlineLines == lines, "outline identical")
        var diffs: [String] = []
        for n in b2.uiDocument.root.allNodes {
            guard let v = b2.liveView(n), let root = b2.canvasRoot, let f = frames[n.id] else { diffs.append("\(n.id): missing"); continue }
            let g = v.convert(v.bounds, to: root)
            if !near(g, f) { diffs.append("\(n.id): \(g) vs \(f)") }
        }
        t.check(diffs.isEmpty && frames.count == b2.uiDocument.root.allNodes.count, "canvas identical (every live view at the same place)", diffs.joined(separator: "; "))
        t.snapshot(b2.window, "builder-save-load")
    }

    static func builderSwiftUIX(_ t: STSelfTest) {
        let dir = tempDir("uix")
        guard let b = newBuilder(t, dir, "SwiftUIX.stui") else { return }
        let kinds = ["SearchBar", "PlaceholderTextView", "ActivityIndicator", "PathControl"]
        var nodes: [String: STUINode] = [:]
        for k in kinds {
            b.select([])
            guard let n = b.addFromPalette(k) else { t.fail("could not add \(k)"); continue }
            nodes[k] = n
            t.check(STUIRegistry.shared.component(k)?.provider == "SwiftUIX", "\(k) comes from the SwiftUIX provider")
        }
        // Spread them out so that they do not overlap.
        var y: CGFloat = 20
        for k in kinds { if let n = nodes[k] { d(b).setFrames([(n, CGRect(origin: CGPoint(x: 20, y: y), size: n.frame!.size))]); y += n.frame!.height + 16 } }
        if let n = nodes["SearchBar"] { b.select([n]); setField(t, b, "placeholder", "Find…") }
        if let n = nodes["PlaceholderTextView"] { b.select([n]); setField(t, b, "placeholder", "Write something…") }
        if let n = nodes["ActivityIndicator"] { b.select([n]); choose(t, b, "style", "large") }
        if let n = nodes["PathControl"] { b.select([n]); setField(t, b, "path", "/Applications") }
        t.pump(0.5)
        let search = nodes["SearchBar"].flatMap { b.liveView($0) } as? STUIXSearchBar
        t.check(search?.placeholder == "Find…" && search.flatMap { findSubview($0, NSSearchField.self) }?.placeholderString == "Find…",
                "SearchBar placeholder reached the hosted NSSearchField")
        let tv = nodes["PlaceholderTextView"].flatMap { b.liveView($0) } as? STUIXPlaceholderTextView
        t.check(tv?.placeholder == "Write something…", "TextView placeholder property")
        let act = nodes["ActivityIndicator"].flatMap { b.liveView($0) } as? STUIXActivityIndicator
        t.check(act?.style == "large" && act.flatMap { findSubview($0, NSProgressIndicator.self) }?.controlSize == .large, "ActivityIndicator style → hosted indicator size",
                "\(act.flatMap { findSubview($0, NSProgressIndicator.self) }?.controlSize.rawValue ?? 99)")
        let path = nodes["PathControl"].flatMap { b.liveView($0) } as? STUIXPathControl
        t.check(path?.path == "/Applications" && path.flatMap { findSubview($0, NSPathControl.self) }?.url?.path == "/Applications", "PathControl path → NSPathControl url")
        for k in kinds {
            guard let v = nodes[k].flatMap({ b.liveView($0) }) else { continue }
            let ink = inkPixels(v)
            t.check(ink > 15, "\(k) rendered non-blank pixels", "\(ink) pixels")
        }
        b.select([])
        t.snapshot(b.window, "builder-swiftuix")
        t.check(b.save(), "saved")
        let text = d(b).text
        t.check((try? STUIDocument.parse(text))?.text == text, "round trip of SwiftUIX kinds")
        // From Smalltalk, a loaded SwiftUIX component behaves like an NSView with properties.
        let p = d(b).path!
        let r = ev(t, "uix := sys loadUI: '\(p)' owner: nil. (uix at: 'searchBar') setText: 'from Smalltalk'. (uix at: 'searchBar') text") as? String
        t.check(r == "from Smalltalk", "ui at: 'searchBar' → setText: / text from Smalltalk", r ?? "nil")
        let r2 = ev(t, "(uix at: 'activityIndicator') setStyle: 'mini'. (uix at: 'activityIndicator') style") as? String
        t.check(r2 == "mini", "activity indicator style from Smalltalk")
        // Without the provider: placeholders, preserved on save.
        STUIRegistry.shared.unregister(SwiftUIXProvider.providerName)
        defer { STalkSwiftUIX.register() }
        do {
            let doc = try STUIDocument.parse(text)
            let ui = try STUILoader.instantiate(doc, baseDirectory: dir, owner: nil, interpreter: nil)
            t.check(ui.warnings.filter { $0.contains("unknown kind") }.count == 4, "without the provider: 4 unknown-kind warnings", ui.warnings.joined(separator: "; "))
            t.check(kinds.allSatisfy { k in ui.viewAt(doc.root.children.first { $0.kind == k }!.id) is STUIPlaceholderView }, "without the provider: placeholders")
            t.check(doc.text == text, "without the provider: saved unchanged")
            ui.show()
            t.pump(0.1)
            t.snapshot(ui.window, "swiftuix-unregistered")
        } catch { t.fail("loading without the provider failed: \(error)") }
    }

    static func d(_ b: BuilderWindowController) -> BuilderDocument { b.uiDocument }

    static func builderGallery(_ t: STSelfTest) {
        let path = (repo as NSString).appendingPathComponent("Examples/15_Gallery/Gallery.stui")
        guard let b = try? BuilderWindowController.open(path: path) else { t.fail("open Gallery.stui"); return }
        b.window?.setFrame(NSRect(x: 40, y: 40, width: 1700, height: 1000), display: true)
        b.select([])
        t.pump(0.6)
        t.check(b.warnings.isEmpty, "every kind instantiated without warnings", b.warnings.joined(separator: "; "))
        let kinds = Set(b.uiDocument.root.allNodes.map { $0.kind })
        let all = Set(STUIRegistry.shared.components.keys)
        t.check(all.isSubset(of: kinds), "the gallery contains every registered kind", "missing: \(all.subtracting(kinds).sorted())")
        let placeholders = b.uiDocument.root.allNodes.filter { b.liveView($0) is STUIPlaceholderView }
        t.check(placeholders.isEmpty, "no placeholders", "\(placeholders.map { $0.id })")
        t.check(!b.uiDocument.isDirty, "opening does not modify the document")
        t.snapshot(b.window, "builder-gallery")
        do {
            let ui = try STUILoader.load(path: path, owner: nil, interpreter: STalk.shared.interpreter)
            t.check(ui.warnings.isEmpty, "runtime load of the gallery without warnings", ui.warnings.joined(separator: "; "))
            ui.show()
            t.pump(0.5)
            t.snapshot(ui.window, "gallery-runtime")
        } catch { t.fail("runtime load of the gallery: \(error)") }
    }

    static func projectStui(_ t: STSelfTest) {
        let dir = tempDir("proj")
        writeFile((dir as NSString).appendingPathComponent("Panel.st"), "NSObject subclass: STPanelOwner [ | label | ]\n")
        let uiPath = (dir as NSString).appendingPathComponent("Panel.stui")
        writeFile(uiPath, STUIDocument.empty(title: "Panel").text)
        let pw = STalk.shared.openProject(dir)
        t.pump(0.2)
        t.check(pw.outlineLines.contains("Panel.stui"), "the sidebar lists the .stui file", "\(pw.outlineLines)")
        if let item = pw.items.first(where: { $0.kind == .document }) {
            let row = pw.outlineView.row(forItem: item)
            pw.outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            t.pump(0.2)
        }
        let full = (uiPath as NSString).standardizingPath
        t.check(BuilderWindowController.openBuilders.contains { $0.uiDocument.path == full || $0.uiDocument.path == (uiPath as NSString).resolvingSymlinksInPath },
                "selecting it opens the builder", "\(BuilderWindowController.openBuilders.map { $0.uiDocument.path ?? "-" })")
        t.snapshot(pw.window, "project-stui")
        let other = (dir as NSString).appendingPathComponent("FromSmalltalk.stui")
        ev(t, "sys editUI: '\(other)'")
        t.check(BuilderWindowController.openBuilders.contains { $0.uiDocument.path?.hasSuffix("FromSmalltalk.stui") == true }, "sys editUI: opens a builder (new document)")
        t.check(STalk.shared.newUIHandler != nil, "File ▸ New UI… is installed")
        let created = (dir as NSString).appendingPathComponent("Created.stui")
        let nb = try? BuilderWindowController.newDocument(at: created)
        t.check(nb != nil && FileManager.default.fileExists(atPath: created), "new UI document created (as File ▸ New UI… does after its panel)")
        pw.refreshOutline()
        t.check(pw.outlineLines.contains("Created.stui"), "refreshed sidebar lists the new UI")
    }
}
