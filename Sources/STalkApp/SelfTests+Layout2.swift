import AppKit
import STalkBuilder
import STalkCore
import STalkKit
import STalkUI

/// Stage 5 selftests: <protocol:> insertion, StackView fill distributions, pins, small fixes.
@MainActor
extension SelfTests {
    // MARK: <protocol:>

    static func builderProtocol(_ t: STSelfTest) {
        let ds = "NSTableViewDataSource", dg = "NSTableViewDelegate"
        func ensure(_ text: String, _ cls: String = "A", _ protocols: [String] = ["NSTableViewDataSource"]) -> (String, [String])? {
            (try? OwnerSource.ensureProtocols(text, className: cls, protocols: protocols, file: "A.st")).map { ($0.text, $0.added) }
        }
        // After the instance variable declaration, with its indentation.
        var r = ensure("NSObject subclass: A [\n\t| a b |\n\n\tfoo [ ^ 1 ]\n]\n")
        t.check(r?.0 == "NSObject subclass: A [\n\t| a b |\n\t<protocol: \(ds)>\n\n\tfoo [ ^ 1 ]\n]\n" && r?.1 == [ds], "inserted after the slot declaration", r?.0 ?? "nil")
        // Already there (any spacing): unchanged.
        let has = "NSObject subclass: A [\n    | a |\n    <protocol:   \(ds) >\n    foo [ ^ 1 ]\n]\n"
        r = ensure(has)
        t.check(r?.0 == has && r?.1 == [], "no change when the pragma is present")
        // Only the missing one, after the existing pragma.
        r = ensure(has, "A", [ds, dg])
        t.check(r?.0 == has.replacingOccurrences(of: " >\n", with: " >\n    <protocol: \(dg)>\n") && r?.1 == [dg], "the missing protocol goes after the existing pragma", r?.0 ?? "nil")
        // No slots: after the class comment; no comment: after the opening bracket.
        r = ensure("NSObject subclass: A [\n    \"A comment\"\n    foo [ ^ 1 ]\n]\n")
        t.check(r?.0 == "NSObject subclass: A [\n    \"A comment\"\n    <protocol: \(ds)>\n    foo [ ^ 1 ]\n]\n", "after the class comment", r?.0 ?? "nil")
        r = ensure("NSObject subclass: A [\n    foo [ ^ 1 ]\n]\n")
        t.check(r?.0 == "NSObject subclass: A [\n    <protocol: \(ds)>\n    foo [ ^ 1 ]\n]\n", "after the opening bracket", r?.0 ?? "nil")
        // One-line class: inline.
        r = ensure("NSObject subclass: A [ | x | foo [ ^ x ] ]\n")
        t.check(r?.0 == "NSObject subclass: A [ | x | <protocol: \(ds)> foo [ ^ x ] ]\n", "inline in a one-line class", r?.0 ?? "nil")
        // The text in a comment, a string or a method is not a declaration.
        let fake = "NSObject subclass: A [\n    \"needs <protocol: \(ds)> one day\"\n    | a |\n    Note := '<protocol: \(ds)>'.\n    foo [ ^ '<protocol: \(ds)>' ]\n]\nNSObject subclass: B [\n    <protocol: \(ds)>\n]\n"
        r = ensure(fake)
        t.check(r?.1 == [ds] && r?.0 == fake.replacingOccurrences(of: "    | a |\n", with: "    | a |\n    <protocol: \(ds)>\n"), "pragmas in comments, strings, methods and other classes do not count", r?.0 ?? "nil")
        t.check(ensure("NSObject subclass: A [\n    foo [ ^ 1 ]\n") == nil && ensure("NSObject subclass: B [ ]\n") == nil, "an unparsable file or a missing class is refused")

        // The flow: a TableView whose owner class lacks the pragma.
        let dir = tempDir("protocol")
        let owner = """
        "Hand-written owner of a table"
        NSObject subclass: STP5TableOwner [
            | table rows |

            init [ super init. rows := {'alpha'. 'beta'. 'gamma'}. ^ self ]
            numberOfRowsInTableView: tv [ ^ rows size ]
            tableView: tv objectValueForTableColumn: col row: i [ ^ rows at: i ]
        ]

        """
        let ownerFile = (dir as NSString).appendingPathComponent("STP5TableOwner.st")
        writeFile(ownerFile, owner)
        let uiPath = (dir as NSString).appendingPathComponent("Table.stui")
        writeFile(uiPath, STUIDocument(owner: "STP5TableOwner", root: STUINode(kind: "Window", id: "window", props: ["size": .numbers([360, 240])], children: [
            STUINode(kind: "TableView", id: "table", props: ["frame": .numbers([20, 20, 320, 160]), "columns": .strings(["Name"])], outlet: "table"),
            STUINode(kind: "Button", id: "reloadButton", props: ["frame": .numbers([20, 196, 100, 32])]),
        ])).text)
        STalk.shared.openProject(dir)
        guard let b = try? BuilderWindowController.open(path: uiPath), let button = b.uiDocument.doc.node(withID: "reloadButton") else { t.fail("open"); return }
        t.check(b.requiredProtocols == [ds, dg], "a TableView requires the data source and delegate protocols")
        let res = b.editHandler(button)
        let expected = owner.replacingOccurrences(of: "    | table rows |\n", with: "    | table rows |\n    <protocol: \(ds)>\n    <protocol: \(dg)>\n")
            .replacingOccurrences(of: "row: i [ ^ rows at: i ]\n]\n", with: "row: i [ ^ rows at: i ]\n\n    reloadButtonClicked: sender [\n        \"Action of reloadButton (Button) in Table.stui.\"\n    ]\n]\n")
        t.check(res?.addedProtocols == [ds, dg], "editing a handler reports the added pragmas", "\(res?.addedProtocols ?? []) \(b.lastMessage)")
        t.check(read(ownerFile) == expected, "the owner file got the pragmas and the stub; every other byte is unchanged", firstDifference(read(ownerFile), expected))
        t.check(b.lastMessage.contains("<protocol: \(ds)>"), "the status line says so", b.lastMessage)
        _ = b.editHandler(button)
        t.check(read(ownerFile) == expected, "a second time changes nothing")
        t.check(b.syncOutlets() == [] && read(ownerFile) == expected, "Sync Outlets changes nothing either")
        // Sync Outlets alone also adds them.
        writeFile(ownerFile, owner)
        res?.projectWindow.fileChangedByTool(ownerFile)
        _ = b.syncOutlets()
        t.check(read(ownerFile) == owner.replacingOccurrences(of: "    | table rows |\n", with: "    | table rows |\n    <protocol: \(ds)>\n    <protocol: \(dg)>\n"),
                "Sync Outlets (and saving) adds the pragmas", firstDifference(read(ownerFile), expected))
        // A new owner file gets the pragmas from the start.
        let ui2 = (dir as NSString).appendingPathComponent("Fresh.stui")
        writeFile(ui2, STUIDocument(root: STUINode(kind: "Window", id: "window", children: [
            STUINode(kind: "TableView", id: "list", props: ["frame": .numbers([20, 20, 300, 160])])])).text)
        if let b2 = try? BuilderWindowController.open(path: ui2), let list = b2.uiDocument.doc.node(withID: "list") {
            let r2 = b2.editHandler(list)
            let text = read((dir as NSString).appendingPathComponent("FreshController.st"))
            t.check(r2?.createdFile == true && text.contains("    | |\n    <protocol: \(ds)>\n    <protocol: \(dg)>\n") && OwnerSource.definedClasses(text) == ["FreshController"],
                    "a created owner class declares the protocols", text)
            // Data source methods written now get the protocol's types: the table shows the rows in test mode.
            let file = (dir as NSString).appendingPathComponent("FreshController.st")
            writeFile(file, text.replacingOccurrences(of: "\n    listSelectionChanged:", with: "\n    numberOfRowsInTableView: tv [ ^ 3 ]\n    tableView: tv objectValueForTableColumn: col row: i [ ^ 'row' ]\n\n    listSelectionChanged:"))
            r2?.projectWindow.fileChangedByTool(file)
            if let ui = b2.enterTestMode() {
                t.pump(0.2)
                let types = NSClassFromString("FreshController").flatMap { class_getInstanceMethod($0, NSSelectorFromString("numberOfRowsInTableView:")) }
                    .flatMap { method_getTypeEncoding($0) }.map { String(cString: $0) } ?? "-"
                t.check((ui.at("list") as? NSTableView)?.numberOfRows == 3 && types.hasPrefix("q"), "test mode: the table gets its rows from the owner (method typed by the protocol)",
                        "\((ui.at("list") as? NSTableView)?.numberOfRows ?? -1) \(types) \(b2.lastMessage)")
                b2.exitTestMode()
                t.pump(0.1)
            } else { t.fail("test mode: \(b2.lastMessage)") }
        }
        // No TableView: nothing is added.
        let ui3 = (dir as NSString).appendingPathComponent("Plain.stui")
        writeFile(ui3, STUIDocument(root: STUINode(kind: "Window", id: "window", children: [
            STUINode(kind: "Button", id: "go", props: ["frame": .numbers([20, 20, 100, 32])])])).text)
        if let b3 = try? BuilderWindowController.open(path: ui3), let go = b3.uiDocument.doc.node(withID: "go") {
            let r3 = b3.editHandler(go)
            t.check(r3?.addedProtocols == [] && !read((dir as NSString).appendingPathComponent("PlainController.st")).contains("protocol"), "no pragma without a TableView")
        }
    }

    // MARK: stack view fill

    static func stackDoc(_ distribution: String, widths: [Double]) -> STUIDocument {
        let kids = widths.enumerated().map { i, w in
            STUINode(kind: i == 1 ? "TextField" : "Button", id: "c\(i)", props: ["frame": .numbers([0, 0, w, 24])])
        }
        let stack = STUINode(kind: "StackView", id: "stack", props: [
            "frame": .numbers([20, 20, 360, 40]), "anchors": .strings(["left", "top", "right"]), "orientation": .string("horizontal"),
            "distribution": .string(distribution)], children: kids)
        return STUIDocument(root: STUINode(kind: "Window", id: "window", props: ["size": .numbers([400, 120]), "title": .string(distribution)], children: [stack]))
    }

    static func layoutStackFill(_ t: STSelfTest) {
        func widths(_ ui: STUIInstance) -> [CGFloat] {
            ui.window.layoutIfNeeded()
            return ["c0", "c1", "c2"].compactMap { id in ui.viewAt(id).map { $0.alignmentRect(forFrame: $0.frame).width.rounded() } }
        }
        func resize(_ ui: STUIInstance, _ w: CGFloat) -> CGFloat {
            ui.window.setContentSize(NSSize(width: w, height: 120))
            ui.window.layoutIfNeeded()
            t.pump(0.1)
            return ui.window.contentView?.frame.width ?? 0
        }
        for dist in ["fill", "fillEqually", "fillProportionally", "gravity"] {
            guard let ui = try? STUILoader.instantiate(stackDoc(dist, widths: [80, 160, 70]), baseDirectory: repo, owner: nil, interpreter: nil) else { t.fail("load \(dist)"); continue }
            ui.show()
            t.pump(0.2)
            let w0 = ui.window.contentView?.frame.width ?? 0
            let s0 = ui.viewAt("stack")?.frame.width ?? 0
            let at400 = widths(ui)
            t.check(w0 == 400 && s0 == 360, "\(dist): the window opens at its design size (400), the stack at 360", "\(w0) \(s0)")
            let wide = resize(ui, 640)
            let at640 = widths(ui)
            let narrow = resize(ui, 350)
            let at350 = widths(ui)
            let stackNarrow = ui.viewAt("stack")?.frame.width ?? 0
            if dist == "gravity" {
                t.check(wide == 640 && at640 == [80, 160, 70], "gravity: children keep their sizes when the window grows", "\(wide) \(at640)")
            } else {
                t.check(wide == 640 && narrow == 350 && stackNarrow == 310, "\(dist): the window resizes freely (640, 350) and the stack follows", "\(wide) \(narrow) \(stackNarrow)")
            }
            // Spacing 8 between three children.
            switch dist {
            case "fill":
                t.check(at400 == [80, 194, 70] && at640 == [80, 434, 70] && at350 == [80, 144, 70], "fill: the longest child takes the difference, the others keep their size", "\(at400) \(at640) \(at350)")
            case "fillEqually":
                t.check(at400.allSatisfy { abs($0 - 115) <= 1 } && at640.allSatisfy { abs($0 - 195) <= 1 } && at350.allSatisfy { abs($0 - 98) <= 1 }, "fillEqually: equal widths", "\(at400) \(at640) \(at350)")
            case "fillProportionally":
                let ok = { (w: [CGFloat], total: CGFloat) in w.count == 3 && abs(w[0] - total * 80 / 310) <= 1.5 && abs(w[1] - total * 160 / 310) <= 1.5 && abs(w[2] - total * 70 / 310) <= 1.5 }
                t.check(ok(at400, 344) && ok(at640, 584) && ok(at350, 294), "fillProportionally: widths keep the ratio of the frames (80:160:70)", "\(at400) \(at640) \(at350)")
            default: break
            }
            if dist == "fillProportionally" { _ = resize(ui, 520); t.snapshot(ui.window, "layout-stack-proportional") }
            ui.close()
        }
        // The same in the builder's canvas, and the distribution can be changed live.
        guard let b = newBuilder(t, tempDir("stackfill"), "Stack.stui") else { return }
        let d = b.uiDocument
        let stack = d.add("StackView", to: d.root, frame: CGRect(x: 20, y: 20, width: 360, height: 40))
        d.setProperty(stack, "orientation", .string("horizontal"))
        let k0 = d.add("Button", to: stack, frame: CGRect(x: 0, y: 0, width: 80, height: 24))
        let k1 = d.add("TextField", to: stack, frame: CGRect(x: 0, y: 0, width: 160, height: 24))
        b.select([stack])
        choose(t, b, "distribution", "fill")
        t.pump(0.1)
        func cw(_ n: STUINode) -> CGFloat { b.liveView(n).map { $0.alignmentRect(forFrame: $0.frame).width.rounded() } ?? -1 }
        t.check(cw(k0) == 80 && cw(k1) == 272, "builder canvas: fill stretches the longest child", "\(cw(k0)) \(cw(k1))")
        choose(t, b, "distribution", "fillProportionally")
        t.pump(0.1)
        t.check(abs(cw(k0) - 352 / 3) <= 1.5 && abs(cw(k1) - 352 * 2 / 3) <= 1.5, "builder canvas: fillProportionally follows the frame widths (1:2)", "\(cw(k0)) \(cw(k1))")
        t.check(k0.frame?.width == 80 && k1.frame?.width == 160, "the model keeps the design widths")
    }

    // MARK: pins

    static let pinsText = """
    {
      "format": 1,
      "root": {
        "children": [
          {
            "id": "field",
            "kind": "TextField",
            "props": { "frame": [20, 20, 440, 22], "pins": { "left": 20, "minWidth": 200, "right": 20, "top": 20 } }
          },
          {
            "id": "capped",
            "kind": "Box",
            "props": { "frame": [20, 60, 300, 60], "pins": { "left": 20, "maxWidth": 300, "right": 160, "top": 60 } }
          },
          {
            "id": "title",
            "kind": "Label",
            "props": { "frame": [190, 150, 100, 16], "pins": { "centerX": 0, "centerY": -2 } }
          },
          {
            "id": "ok",
            "kind": "Button",
            "props": { "frame": [364, 268, 96, 32], "pins": { "bottom": 20, "right": 20 }, "title": "OK" }
          },
          {
            "id": "cancel",
            "kind": "Button",
            "props": { "frame": [260, 268, 96, 32], "pins": { "bottom": 20, "right": { "gap": 8, "to": "ok" } }, "title": "Cancel" }
          },
          {
            "id": "list",
            "kind": "TextView",
            "props": { "frame": [20, 180, 440, 76], "pins": { "bottom": { "gap": 12, "to": "ok" }, "left": 20, "right": 20, "top": 180 } }
          },
          {
            "id": "plain",
            "kind": "Label",
            "props": { "anchors": ["left", "bottom"], "frame": [20, 276, 100, 16], "text": "anchored" }
          }
        ],
        "id": "window",
        "kind": "Window",
        "props": { "size": [480, 320], "title": "Pins" }
      }
    }

    """

    static func layoutPins(_ t: STSelfTest) {
        guard let doc = try? STUIDocument.parse(pinsText) else { t.fail("parse"); return }
        let saved = doc.text
        t.check((try? STUIDocument.parse(saved))?.text == saved && saved.contains("\"to\": \"ok\""),
                "a document with pins round-trips byte for byte", saved)
        let cancel = doc.node(withID: "cancel")?.pins
        t.check(cancel?.right == STUIPin(8, to: "ok") && cancel?.bottom == STUIPin(20) && cancel?.left == nil, "pins are read (number = parent, {to, gap} = sibling)")
        // The design frames are what the pins give at the design size.
        for n in doc.root.children {
            guard let p = n.pins, let f = n.frame else { continue }
            let r = p.resolve(frame: f, parent: CGSize(width: 480, height: 320)) { id in doc.node(withID: id)?.frame }
            t.check(r == f, "\(n.id): the frame agrees with its pins at the design size", "\(r) vs \(f)")
        }
        guard let ui = try? STUILoader.instantiate(doc, baseDirectory: repo, owner: nil, interpreter: nil), let content = ui.window.contentView else { t.fail("load"); return }
        t.check(ui.warnings.isEmpty, "no warnings", ui.warnings.joined(separator: "; "))
        ui.show()
        t.pump(0.2)
        /// Top-left frame of a node's view in the window content.
        func frame(_ id: String) -> CGRect {
            ui.window.layoutIfNeeded()
            guard let v = ui.viewAt(id) else { return .zero }
            let f = v.frame
            return CGRect(x: f.minX, y: content.bounds.height - f.maxY, width: f.width, height: f.height)
        }
        var bad: [String] = []
        for n in doc.root.children { if let f = n.frame, !near(frame(n.id), f) { bad.append("\(n.id): \(frame(n.id)) vs \(f)") } }
        t.check(bad.isEmpty, "at the design size every view is at its frame (Auto Layout agrees with the document)", bad.joined(separator: "; "))
        t.snapshot(ui.window, "layout-pins")
        ui.window.setContentSize(NSSize(width: 680, height: 420))
        t.pump(0.1)
        t.check(content.frame.size == CGSize(width: 680, height: 420), "the window resizes", "\(content.frame.size)")
        t.check(near(frame("field"), CGRect(x: 20, y: 20, width: 640, height: 22)), "left + right pins: the width follows the window", "\(frame("field"))")
        t.check(near(frame("capped"), CGRect(x: 20, y: 60, width: 300, height: 60)), "maxWidth: stops growing, stays at its left pin; the window is not held back", "\(frame("capped"))")
        t.check(near(frame("title"), CGRect(x: 290, y: 200, width: 100, height: 16)), "centre pins: stays centred (with its offset)", "\(frame("title"))")
        t.check(near(frame("ok"), CGRect(x: 564, y: 368, width: 96, height: 32)), "right + bottom pins: follows the corner", "\(frame("ok"))")
        t.check(near(frame("cancel"), CGRect(x: 460, y: 368, width: 96, height: 32)), "pin to a sibling: stays 8 points left of OK", "\(frame("cancel"))")
        t.check(near(frame("list"), CGRect(x: 20, y: 180, width: 640, height: 176)), "bottom pinned to a sibling's top: fills the space above the buttons", "\(frame("list"))")
        t.check(near(frame("plain"), CGRect(x: 20, y: 376, width: 100, height: 16)), "a sibling with anchors (no pins) still works next to them", "\(frame("plain"))")
        t.snapshot(ui.window, "layout-pins-wide")
        // A minimum size holds the window (as Auto Layout does).
        ui.window.setContentSize(NSSize(width: 150, height: 320))
        t.pump(0.1)
        t.check(abs(content.frame.width - 240) <= 1 && near(frame("field"), CGRect(x: 20, y: 20, width: 200, height: 22)), "minWidth 200 + margins: the window cannot get narrower than 240", "\(content.frame.width) \(frame("field"))")
        ui.close()
        // Problems are warnings; the rest still loads.
        guard let d2 = try? STUIDocument.parse(pinsText) else { return }
        d2.node(withID: "list")?.props["pins"] = .object(["bottom": .object(["gap": .number(12), "to": .string("nobody")]), "left": .number(20)])
        d2.node(withID: "title")?.props["pins"] = .object(["centerX": .string("middle"), "future": .number(1)])
        let broken = d2.text
        if let d3 = try? STUIDocument.parse(broken), let ui2 = try? STUILoader.instantiate(d3, baseDirectory: repo, owner: nil, interpreter: nil) {
            t.check(ui2.warnings.contains { $0.contains("'nobody'") && $0.contains("not a sibling") } && ui2.warnings.contains { $0.contains("pins.centerX must be a number") },
                    "a pin to a missing sibling and a wrong type are warnings", ui2.warnings.joined(separator: "; "))
            t.check(d3.text == broken && broken.contains("\"future\": 1"), "…and the file is preserved (unknown pin keys too)")
            ui2.close()
        } else { t.fail("broken pins did not load") }
    }

    static func builderPins(_ t: STSelfTest) {
        let dir = tempDir("pins")
        guard let b = newBuilder(t, dir, "Pins.stui") else { return }
        let d = b.uiDocument
        d.add("TextField", to: d.root, frame: CGRect(x: 24, y: 24, width: 200, height: 22))
        d.add("Button", to: d.root, frame: CGRect(x: 360, y: 264, width: 96, height: 32))
        d.add("Button", to: d.root, frame: CGRect(x: 256, y: 264, width: 96, height: 32))
        // Undo replaces the node objects: look them up by id (the OK button is renamed on the way).
        func n(_ id: String) -> STUINode { d.doc.node(withID: id) ?? d.root }
        var field: STUINode { n("textField") }
        var ok: STUINode { d.doc.node(withID: "okButton") ?? n("button") }
        var cancel: STUINode { n("button2") }
        t.pump(0.1)
        let base = d.text
        func pins(_ n: STUINode) -> String { n.props["pins"]?.brief ?? "-" }
        b.select([field])
        press(t, b, "anchor.right")
        t.check(b.inspectorControl("pin.left") == nil, "pin editors are hidden until pins are used")
        press(t, b, "pins.enabled")
        t.check(pins(field) == "{\"left\": 24, \"right\": 256, \"top\": 24}" && field.props["anchors"] == nil && field.frame == CGRect(x: 24, y: 24, width: 200, height: 22),
                "Use pins: the anchors become pins with the distances of the frame; nothing moves", pins(field))
        t.check(b.inspectorControl("pin.left") != nil && (b.inspectorControl("anchor.left") as? NSButton)?.isEnabled == false, "the pin editors appear; the anchor buttons are disabled")
        setField(t, b, "pin.right.value", "20")
        t.check(field.frame == CGRect(x: 24, y: 24, width: 436, height: 22), "typing a distance moves the edge (left and right pinned: the width changes)", "\(field.frame ?? .zero)")
        if let v = b.liveView(field), let root = b.canvasRoot { t.check(near(v.convert(v.bounds, to: root).size.width, 436), "the canvas shows it", "\(v.frame)") }
        setField(t, b, "pin.minWidth", "120")
        t.check(pins(field) == "{\"left\": 24, \"minWidth\": 120, \"right\": 20, \"top\": 24}", "minimum width", pins(field))
        // Dragging on the canvas updates the distances.
        let s = center(b.canvasRect(field))
        drag(b, from: s, to: NSPoint(x: s.x, y: s.y + 16), mods: .option)
        t.check(field.frame?.minY == 40 && field.pins?.top == STUIPin(40) && field.pins?.right == STUIPin(20), "a drag keeps the pins and updates their distances", "\(field.frame ?? .zero) \(pins(field))")
        // OK: bottom-right corner. Cancel: to the left of OK.
        b.select([ok])
        press(t, b, "pins.enabled")
        press(t, b, "pin.left"); press(t, b, "pin.top"); press(t, b, "pin.right"); press(t, b, "pin.bottom")
        t.check(pins(ok) == "{\"bottom\": 24, \"right\": 24}" && ok.frame == CGRect(x: 360, y: 264, width: 96, height: 32), "switching pins on and off measures from the frame", pins(ok))
        b.select([cancel])
        press(t, b, "pins.enabled")
        press(t, b, "pin.left"); press(t, b, "pin.top"); press(t, b, "pin.right"); press(t, b, "pin.bottom")
        choose(t, b, "pin.right.to", "button")
        t.check(pins(cancel) == "{\"bottom\": 24, \"right\": {\"gap\": 8, \"to\": \"button\"}}" && cancel.frame?.minX == 256, "pin to a sibling: the gap is measured from the frames", pins(cancel))
        setField(t, b, "pin.right.value", "12")
        t.check(cancel.frame?.maxX == 348, "typing a gap moves the component", "\(cancel.frame ?? .zero)")
        t.snapshot(b.window, "builder-pins")
        // Renaming the sibling keeps the pin; resizing the window keeps the frames and updates the distances.
        b.select([ok])
        setField(t, b, "id", "okButton")
        t.check(cancel.pins?.right?.to == "okButton", "renaming the sibling updates the pin", pins(cancel))
        b.select([])
        setField(t, b, "size.width", "600")
        t.check(ok.frame?.minX == 360 && ok.pins?.right == STUIPin(144) && field.pins?.right == STUIPin(140) && cancel.pins?.right == STUIPin(12, to: "okButton"),
                "window resized in the builder: frames stay, distances follow", "\(pins(ok)) \(pins(field))")
        d.undoManager.undo()
        // Moving OK: Cancel stays where it is in the builder; its gap follows.
        b.select([ok])
        key(b, 123, mods: .shift)
        t.check(ok.frame?.minX == 350 && ok.pins?.right == STUIPin(34) && cancel.pins?.right == STUIPin(2, to: "okButton"), "nudging a sibling updates gaps that refer to it", "\(pins(ok)) \(pins(cancel))")
        d.undoManager.undo()
        // Centre.
        d.add("Label", to: d.root, frame: CGRect(x: 30, y: 150, width: 100, height: 16))
        var label: STUINode { n("label") }
        b.select([label])
        press(t, b, "pins.enabled")
        press(t, b, "pin.centerX")
        t.check(label.frame?.minX == 190 && pins(label) == "{\"centerX\": 0, \"top\": 150}", "Center Horizontally moves it to the centre and replaces the left/right pins", "\(label.frame ?? .zero) \(pins(label))")
        // The loaded UI behaves as designed.
        if let ui = try? STUILoader.instantiate(d.doc.copy(), baseDirectory: dir, owner: nil, interpreter: nil), let content = ui.window.contentView {
            ui.show()
            ui.window.setContentSize(NSSize(width: 700, height: 400))
            ui.window.layoutIfNeeded()
            t.pump(0.1)
            func x(_ id: String) -> CGRect { ui.viewAt(id)?.frame ?? .zero }
            t.check(ui.warnings.isEmpty && near(x("textField").width, 700 - 44) && near(x("okButton").maxX, 700 - 24) && near(x("okButton").minX - x("button2").maxX, 12)
                    && near(x("label").midX, 350) && near(x("okButton").minY, 24), "runtime: resizing the window moves and stretches the pinned components",
                    "\(x("textField")) \(x("okButton")) \(x("button2")) \(x("label")) \(ui.warnings)")
            _ = content
            ui.close()
        } else { t.fail("runtime load") }
        // Deleting the sibling: the pin falls back to the parent. Pasting a pinned pair keeps the pin between the copies.
        b.select([ok, cancel])
        commandKey(b, "c")
        commandKey(b, "v")
        let copies = b.selection
        t.check(copies.count == 2 && copies[1].pins?.right?.to == copies[0].id && copies[0].id != "okButton", "pasted pair: the pin points to the pasted sibling", "\(ids(copies)) \(copies.last.map { pins($0) } ?? "-")")
        d.undoManager.undo()
        b.select([ok])
        key(b, 51)
        t.check(cancel.pins?.right == STUIPin(480 - 348), "deleting the sibling turns the pin into a pin to the parent", pins(cancel))
        d.undoManager.undo()
        // Back to anchors.
        b.select([field])
        press(t, b, "pins.enabled")
        t.check(field.props["pins"] == nil && field.anchors == [.left, .top, .right] && b.inspectorControl("pin.left") == nil, "switching pins off gives the matching anchors", "\(field.props["anchors"]?.brief ?? "-")")
        d.undoManager.undo()
        t.check(field.props["pins"] != nil && b.inspectorControl("pin.left") != nil, "undo brings the pins and their editors back")
        // Save, reopen, undo everything.
        t.check(b.save(), "saved")
        let saved = read(d.path!)
        t.check((try? STUIDocument.parse(saved))?.text == saved && saved.contains("\"pins\": {"), "the saved file round-trips")
        var steps = 0
        while d.text != base && d.undoManager.canUndo { d.undoManager.undo(); steps += 1 }
        t.check(d.text == base, "undo all (\(steps) steps) → the document before pins, byte for byte", firstDifference(d.text, base))
        t.check(!base.contains("pins"), "documents without pins have no pins key")
    }

    static func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) <= 1 }

    // MARK: small fixes

    static func builderPolish(_ t: STSelfTest) {
        guard let b = newBuilder(t, tempDir("polish"), "Polish.stui") else { return }
        // Inspector labels follow the .stui keys: Color, not Colour.
        let labels = STUIRegistry.shared.components.values.flatMap { c in c.properties.map { $0.label } + [c.displayName] }
        t.check(!labels.contains { $0.contains("Colour") } && STUIRegistry.shared.component("Label")?.property("textColor")?.label == "Color"
                && STUIRegistry.shared.component("ColorWell")?.displayName == "Color Well", "labels say Color", "\(labels.filter { $0.contains("olour") })")
        // Palette group headers scroll with their rows.
        let o = b.paletteOutline
        t.check(!o.floatsGroupRows, "palette group rows do not float")
        b.window?.layoutIfNeeded()
        o.scrollRowToVisible(o.numberOfRows - 1)
        if let clip = o.enclosingScrollView?.contentView {
            let y = max(0, o.rect(ofRow: 9).minY + 6)
            clip.scroll(to: NSPoint(x: 0, y: y))
            o.enclosingScrollView?.reflectScrolledClipView(clip)
        }
        t.pump(0.2)
        t.snapshot(b.window, "builder-palette-scrolled")
        t.check(o.enclosingScrollView?.contentView.bounds.minY ?? 0 > 0, "palette scrolled for the snapshot")
    }
}
