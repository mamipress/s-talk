import AppKit
import STalkBuilder
import STalkCore
import STalkKit
import STalkSwiftUIX
import STalkUI

/// Stage 4 GUI selftests: the .stui format, the runtime loader, the UI builder, handler editing, SwiftUIX.
@MainActor
extension SelfTests {
    static var stage4: [STSelfTest.Scenario] {
        [
            .init("stui-roundtrip", stuiRoundtrip),
            .init("stui-handwritten", stuiHandwritten),
            .init("stui-errors", stuiErrors),
            .init("stui-coordinates", stuiCoordinates),
            .init("loader-counter", loaderCounter),
            .init("loader-table", loaderTable),
            .init("builder-add", builderAdd),
            .init("builder-mouse", builderMouse),
            .init("builder-inspector", builderInspector),
            .init("builder-undo", builderUndo),
            .init("builder-container", builderContainer),
            .init("builder-handler", builderHandler),
            .init("builder-test-mode", builderTestMode),
            .init("builder-save-load", builderSaveLoad),
            .init("builder-swiftuix", builderSwiftUIX),
            .init("builder-gallery", builderGallery),
            .init("project-stui", projectStui),
        ]
    }

    // MARK: helpers

    static var repo: String { FileManager.default.currentDirectoryPath }

    static func tempDir(_ name: String) -> String {
        let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-st4-\(name)-\(getpid())-\(Int(Date().timeIntervalSince1970 * 1000) % 100000)")
        try? FileManager.default.removeItem(atPath: d)
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    static func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    static func newBuilder(_ t: STSelfTest, _ dir: String, _ name: String) -> BuilderWindowController? {
        do {
            let b = try BuilderWindowController.newDocument(at: (dir as NSString).appendingPathComponent(name))
            b.window?.makeKeyAndOrderFront(nil)
            t.pump(0.2)
            return b
        } catch { t.fail("could not create a builder document: \(error)"); return nil }
    }

    /// Sends a synthesized mouse event to the builder window at a point in overlay coordinates.
    static func mouse(_ b: BuilderWindowController, _ type: NSEvent.EventType, _ p: NSPoint, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) {
        guard let w = b.window else { return }
        let wp = b.overlayView.convert(p, to: nil)
        guard let e = NSEvent.mouseEvent(with: type, location: wp, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1) else { return }
        w.sendEvent(e)
    }

    static func click(_ b: BuilderWindowController, _ p: NSPoint, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) {
        mouse(b, .leftMouseDown, p, clicks: clicks, mods: mods)
        mouse(b, .leftMouseUp, p, clicks: clicks, mods: mods)
    }

    /// Press, drag in steps, release.
    static func drag(_ b: BuilderWindowController, from a: NSPoint, to z: NSPoint, mods: NSEvent.ModifierFlags = []) {
        mouse(b, .leftMouseDown, a, mods: mods)
        for i in 1...6 {
            let f = CGFloat(i) / 6
            mouse(b, .leftMouseDragged, NSPoint(x: a.x + (z.x - a.x) * f, y: a.y + (z.y - a.y) * f), mods: mods)
        }
        mouse(b, .leftMouseUp, z, mods: mods)
    }

    static func key(_ b: BuilderWindowController, _ code: UInt16, _ chars: String = "", mods: NSEvent.ModifierFlags = []) {
        guard let w = b.window else { return }
        w.makeFirstResponder(b.overlayView)
        guard let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                       isARepeat: false, keyCode: code) else { return }
        w.sendEvent(e)
    }

    static func center(_ r: NSRect?) -> NSPoint { NSPoint(x: r?.midX ?? 0, y: r?.midY ?? 0) }

    /// Sets a text field in the inspector and sends its action (as pressing Return does).
    static func setField(_ t: STSelfTest, _ b: BuilderWindowController, _ name: String, _ value: String) {
        guard let f = b.inspectorControl(name) as? NSTextField else { t.fail("inspector has no text field '\(name)'"); return }
        f.stringValue = value
        f.sendAction(f.action, to: f.target)
    }

    static func press(_ t: STSelfTest, _ b: BuilderWindowController, _ name: String) {
        guard let c = b.inspectorControl(name) as? NSButton else { t.fail("inspector has no button '\(name)'"); return }
        c.performClick(nil)
    }

    static func choose(_ t: STSelfTest, _ b: BuilderWindowController, _ name: String, _ title: String) {
        guard let p = b.inspectorControl(name) as? NSPopUpButton else { t.fail("inspector has no pop-up '\(name)'"); return }
        p.selectItem(withTitle: title)
        p.sendAction(p.action, to: p.target)
    }

    static func near(_ a: NSRect, _ b: NSRect, _ tol: CGFloat = 1) -> Bool {
        abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.width - b.width) <= tol && abs(a.height - b.height) <= tol
    }

    /// Number of pixels in a view's area that differ clearly from the window background around it (0 = blank).
    /// Rendered through its window's content view, as the snapshots are (opaque background, SwiftUI layers included).
    static func inkPixels(_ v: NSView) -> Int {
        guard let content = v.window?.contentView else { return 0 }
        content.layoutSubtreeIfNeeded()
        content.display()
        guard let rep = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { return 0 }
        content.cacheDisplay(in: content.bounds, to: rep)
        let r = v.convert(v.bounds, to: content)
        let sx = CGFloat(rep.pixelsWide) / content.bounds.width, sy = CGFloat(rep.pixelsHigh) / content.bounds.height
        // Bitmap rows go top-down; the content view is not flipped.
        let x0 = Int(r.minX * sx), x1 = Int(r.maxX * sx)
        let y0 = Int((content.bounds.height - r.maxY) * sy), y1 = Int((content.bounds.height - r.minY) * sy)
        guard let ref = rep.colorAt(x: max(x0 - 2, 0), y: max(y0 - 2, 0)) else { return 0 }
        var count = 0
        for y in stride(from: max(y0, 0), to: min(y1, rep.pixelsHigh), by: 2) {
            for x in stride(from: max(x0, 0), to: min(x1, rep.pixelsWide), by: 2) {
                guard let c = rep.colorAt(x: x, y: y) else { continue }
                let d = abs(c.redComponent - ref.redComponent) + abs(c.greenComponent - ref.greenComponent) + abs(c.blueComponent - ref.blueComponent)
                if d > 0.15 { count += 1 }
            }
        }
        return count
    }

    static func findSubview<T: NSView>(_ v: NSView, _ type: T.Type) -> T? {
        if let x = v as? T { return x }
        for s in v.subviews { if let x = findSubview(s, type) { return x } }
        return nil
    }

    /// Captures callback errors while running `body`.
    static func capturingErrors(_ body: () -> Void) -> [STError] {
        let I = STalk.shared.interpreter
        let saved = I.errorHandler
        nonisolated(unsafe) var errors: [STError] = []
        I.errorHandler = { errors.append($0) }
        body()
        I.errorHandler = saved
        return errors
    }

    // MARK: format

    static func stuiRoundtrip(_ t: STSelfTest) {
        for rel in ["Examples/14_CounterUI/Counter.stui", "Examples/15_Gallery/Gallery.stui"] {
            let path = (repo as NSString).appendingPathComponent(rel)
            let text = read(path)
            do {
                let doc = try STUIDocument.parse(text)
                t.check(doc.text == text, "\(rel): load → save is byte-identical", firstDifference(doc.text, text))
                let out = (tempDir("rt") as NSString).appendingPathComponent("copy.stui")
                try doc.save(path: out)
                t.check(read(out) == text, "\(rel): the saved file has the same bytes")
                let again = try STUIDocument.parse(doc.text)
                t.check(again == doc, "\(rel): save → load gives an equal model")
                t.check(again.root.allNodes.count == doc.root.allNodes.count && again.root.allNodes.count > 3, "\(rel): \(doc.root.allNodes.count) nodes")
            } catch { t.fail("\(rel) did not load: \(error)") }
        }
    }

    static func firstDifference(_ a: String, _ b: String) -> String {
        let x = Array(a), y = Array(b)
        var i = 0
        while i < min(x.count, y.count), x[i] == y[i] { i += 1 }
        return "first difference at \(i): '\(String(x[i..<min(i + 40, x.count)]))' vs '\(String(y[i..<min(i + 40, y.count)]))'"
    }

    static func stuiHandwritten(_ t: STSelfTest) {
        let text = """
        {"root": {"props": {"size": [300, 200], "title": "Hand"}, "kind": "Window",
          "children": [ {"props": {"text": "Hi", "frame": [10, 10, 100, 20]}, "kind": "Label", "id": "greeting"},
                        {"kind": "Button", "action": "go:", "props": {"frame": [10, 40, 80, 32]}} ]},
         "format": 1}
        """
        do {
            let doc = try STUIDocument.parse(text)
            let ui = try STUILoader.instantiate(doc, baseDirectory: NSTemporaryDirectory(), owner: nil, interpreter: STalk.shared.interpreter)
            t.check(ui.warnings.isEmpty, "no warnings", ui.warnings.joined(separator: "; "))
            t.check(ui.window.title == "Hand" && ui.window.contentLayoutRect.size == NSSize(width: 300, height: 200), "window title and size",
                    "\(ui.window.title) \(ui.window.contentLayoutRect.size)")
            let label = ui.at("greeting") as? NSTextField
            t.check(label?.stringValue == "Hi", "label text")
            t.check(label.map { near($0.frame, NSRect(x: 10, y: 170, width: 100, height: 20)) } ?? false, "top-left frame converted to AppKit",
                    "\(label?.frame ?? .zero)")
            let button = ui.at("button") as? NSButton
            t.check(button?.title == "Button", "omitted props take the component defaults (id 'button' generated, title 'Button')")
            t.check(doc.node(withID: "button")?.action == "go:", "action kept")
            let saved = doc.text
            t.check(saved.contains("\"format\": 1,\n  \"root\": {\n    \"children\": ["), "saved with sorted keys and indentation")
            t.check((try? STUIDocument.parse(saved)) == doc, "re-reading the saved text gives the same model")
            ui.show()
            t.pump(0.2)
            t.snapshot(ui.window, "stui-handwritten")
        } catch { t.fail("hand-written document failed: \(error)") }
    }

    static func stuiErrors(_ t: STSelfTest) {
        func parseError(_ s: String) -> STUIError? { do { _ = try STUIDocument.parse(s); return nil } catch let e as STUIError { return e } catch { return nil } }
        let bad = parseError("{\n  \"format\": 1,\n  \"root\": {\"kind\": \"Window\",, }\n}")
        t.check(bad?.line == 3 && bad?.column != nil && bad!.message.contains("malformed JSON at line 3"), "malformed JSON: error with position", bad?.message ?? "no error")
        let wrong = parseError("{\"format\": 2, \"root\": {\"kind\": \"Window\"}}")
        t.check(wrong?.message.contains("unsupported format 2") == true, "wrong format number", wrong?.message ?? "no error")
        let noKind = parseError("{\"format\": 1, \"root\": {\"kind\": \"Window\", \"children\": [{\"id\": \"x\"}]}}")
        t.check(noKind?.message.contains("root.children[0] has no \"kind\"") == true, "node without kind names its path", noKind?.message ?? "")

        _ = ev(t, "NSObject subclass: STUIErrOwner [ | x | ]")
        let text = """
        {"format": 1, "owner": "STUIErrOwner", "root": {"kind": "Window", "props": {"size": [360, 260]}, "children": [
          {"kind": "FancyWidget", "id": "fancy", "props": {"frame": [10, 10, 140, 40], "glow": 3}, "children": [{"kind": "Label", "id": "inner"}]},
          {"kind": "Label", "id": "lbl", "props": {"frame": [10, 60, 140, 20], "text": 42, "sparkle": true}},
          {"kind": "CustomView", "id": "custom", "props": {"frame": [10, 90, 140, 40], "className": "NoSuchViewClass"}},
          {"kind": "Button", "id": "btn", "action": "nothing:", "props": {"frame": [10, 140, 120, 32], "title": "Missing"}},
          {"kind": "Label", "id": "badFrame", "props": {"frame": "wide"}}
        ]}}
        """
        do {
            let doc = try STUIDocument.parse(text)
            let owner = ev(t, "STUIErrOwner new")
            let ui = try STUILoader.instantiate(doc, baseDirectory: NSTemporaryDirectory(), owner: owner, interpreter: STalk.shared.interpreter)
            let w = ui.warnings.joined(separator: "\n")
            t.check(w.contains("unknown kind 'FancyWidget'") && ui.viewAt("fancy") is STUIPlaceholderView, "unknown kind: placeholder + warning", w)
            t.check(w.contains("unknown property 'sparkle'"), "unknown property: warning", w)
            t.check(w.contains("property 'text' must be a string") && (ui.at("lbl") as? NSTextField)?.stringValue == "Label",
                    "wrong property type: ignored with a warning (default used)", w)
            t.check(w.contains("missing class NoSuchViewClass") && ui.viewAt("custom") is STUIPlaceholderView, "missing custom class: placeholder + warning", w)
            t.check(w.contains("no method #nothing:"), "missing action method: warning at load", w)
            t.check(w.contains("frame must be [x, y, width, height]"), "bad frame: warning", w)
            let saved = doc.text
            t.check(saved.contains("\"kind\": \"FancyWidget\"") && saved.contains("\"glow\": 3") && saved.contains("\"sparkle\": true") && saved.contains("\"id\": \"inner\""),
                    "unknown kinds and properties are preserved on save")
            ui.show()
            t.pump(0.2)
            t.snapshot(ui.window, "stui-errors")
            let errors = capturingErrors { (ui.at("btn") as? NSButton)?.performClick(nil) }
            t.check(errors.first is STMessageNotUnderstood && errors.first!.report.contains("nothing:"),
                    "clicking: a Smalltalk MessageNotUnderstood error, no crash", errors.map { $0.report }.joined(separator: "; "))
            t.check(NSApp.isRunning, "still running")
        } catch { t.fail("error document failed to build: \(error)") }
        let r = ev(t, "[sys loadUI: '/nonexistent/x.stui' owner: nil. 'no error'] on: Error do: [:e | e messageText]") as? String
        t.check(r?.contains("cannot read") == true, "sys loadUI: with a missing file is a Smalltalk error", r ?? "nil")
        let dir = tempDir("err")
        writeFile((dir as NSString).appendingPathComponent("bad.stui"), "{\"format\": 1, \"root\": [}")
        let r2 = ev(t, "[sys loadUI: '\(dir)/bad.stui' owner: nil. 'no error'] on: Error do: [:e | e messageText]") as? String
        t.check(r2?.contains("malformed JSON at line 1") == true, "sys loadUI: with malformed JSON is a Smalltalk error with position", r2 ?? "nil")
    }

    static func stuiCoordinates(_ t: STSelfTest) {
        func child(_ id: String, _ anchors: [String]?) -> String {
            "{\"kind\": \"Label\", \"id\": \"\(id)\", \"props\": {\"frame\": [10, 20, 100, 30]" + (anchors.map { ", \"anchors\": [" + $0.map { "\"\($0)\"" }.joined(separator: ", ") + "]" } ?? "") + "}}"
        }
        let cases: [(String, [String]?, NSRect)] = [
            ("topLeft", nil, NSRect(x: 10, y: 350, width: 100, height: 30)),
            ("bottomRight", ["right", "bottom"], NSRect(x: 110, y: 250, width: 100, height: 30)),
            ("leftRight", ["left", "right"], NSRect(x: 10, y: 250 + 100 * 250 / 270, width: 200, height: 30)),
            ("all", ["left", "top", "right", "bottom"], NSRect(x: 10, y: 250, width: 200, height: 130)),
            ("none", [], NSRect(x: 10 + 100 * 10 / 300, y: 250 + 100 * 250 / 270, width: 100, height: 30)),
            ("topBottom", ["top", "bottom"], NSRect(x: 10 + 100 * 10 / 300, y: 250, width: 100, height: 130)),
        ]
        let text = "{\"format\": 1, \"root\": {\"kind\": \"Window\", \"props\": {\"size\": [400, 300]}, \"children\": [" +
            cases.map { child($0.0, $0.1) }.joined(separator: ", ") + "]}}"
        do {
            let ui = try STUILoader.instantiate(try STUIDocument.parse(text), baseDirectory: NSTemporaryDirectory(), owner: nil, interpreter: nil)
            for c in cases {
                let v = ui.viewAt(c.0)
                t.check(v.map { near($0.frame, NSRect(x: 10, y: 250, width: 100, height: 30)) } ?? false, "\(c.0): initial frame from the top-left frame", "\(v?.frame ?? .zero)")
            }
            ui.show()
            ui.window.setContentSize(NSSize(width: 500, height: 400))
            t.pump(0.1)
            for c in cases {
                let v = ui.viewAt(c.0)
                t.check(v.map { near($0.frame, c.2, 1) } ?? false, "\(c.0): frame after growing the window by 100×100", "got \(v?.frame ?? .zero), expected \(c.2)")
            }
            // A flipped parent (scroll view document): top-left frames apply directly, top anchor = min-Y margin.
            t.check(STUILayout.mask([.left, .top], flipped: true) == [.maxXMargin, .maxYMargin] &&
                    STUILayout.mask([.left, .top], flipped: false) == [.maxXMargin, .minYMargin], "anchor masks for flipped and unflipped parents")
            let doc = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            let flipped = STUIScrollDocumentView(frame: NSRect(x: 0, y: 0, width: 100, height: 100))
            t.check(STUILayout.appKitFrame(CGRect(x: 1, y: 2, width: 3, height: 4), in: flipped) == CGRect(x: 1, y: 2, width: 3, height: 4) &&
                    STUILayout.appKitFrame(CGRect(x: 1, y: 2, width: 3, height: 4), in: doc) == CGRect(x: 1, y: 94, width: 3, height: 4), "frame conversion")
        } catch { t.fail("coordinates document failed: \(error)") }
    }

    // MARK: loader

    static func loaderCounter(_ t: STSelfTest) {
        guard let dir = copyExample("14_CounterUI") else { t.fail("could not copy Examples/14_CounterUI"); return }
        ev(t, "sys fileIn: '\(dir)/CounterController.st'")
        ev(t, "counterOwner := CounterController new. counterUI := sys loadUI: '\(dir)/Counter.stui' owner: counterOwner")
        guard let ui = STalk.shared.interpreter.workspaceValue("counterUI") as? STUIInstance else { t.fail("sys loadUI:owner: did not answer a UI"); return }
        t.check(ui.warnings.isEmpty, "no warnings", ui.warnings.joined(separator: "; "))
        t.check(ev(t, "(counterOwner valueForKey: 'countLabel') == (counterUI at: 'countLabel')") as? NSNumber == true, "outlet countLabel set on the Smalltalk owner")
        ui.show()
        let plus = ui.at("incrementButton") as? NSButton, reset = ui.at("resetButton") as? NSButton, label = ui.at("countLabel") as? NSTextField
        plus?.performClick(nil)
        plus?.performClick(nil)
        t.check(label?.stringValue == "2", "+1 clicked twice → label 2 (through the Smalltalk action)", label?.stringValue ?? "nil")
        t.check((ev(t, "counterOwner count") as? NSNumber)?.intValue == 2, "owner count is 2")
        t.pump(0.1)
        t.snapshot(ui.window, "loader-counter")
        reset?.performClick(nil)
        t.check(label?.stringValue == "0", "reset → 0")
        t.check(ev(t, "counterUI window title") as? String == "Counter", "ui window title from Smalltalk")
        ui.close()
        t.pump(0.1)
        // As a project: main.st loads and shows the UI.
        let before = STUIInstance.open.count
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        t.check(STUIInstance.open.count == before + 1 && STUIInstance.open.last?.window.title == "Counter" && STUIInstance.open.last!.window.isVisible,
                "opening Examples/14_CounterUI as a project shows the Counter window", "\(STUIInstance.open.map { $0.window.title })")
        t.check(pw.outlineLines.contains("Counter.stui"), "the project sidebar lists Counter.stui", "\(pw.outlineLines)")
        if let p = STUIInstance.open.last?.at("incrementButton") as? NSButton { p.performClick(nil) }
        t.check((STUIInstance.open.last?.at("countLabel") as? NSTextField)?.stringValue == "1", "the project's counter works")
    }

    static func loaderTable(_ t: STSelfTest) {
        ev(t, """
        NSObject subclass: STUITableOwner [
            | table rows picked |
            <protocol: NSTableViewDataSource>
            init [ super init. rows := {'alpha'. 'beta'. 'gamma'}. ^ self ]
            numberOfRowsInTableView: tv [ ^ rows size ]
            tableView: tv objectValueForTableColumn: col row: i [ ^ (rows at: i) , '/' , col identifier ]
            rowsChanged: sender [ picked := table selectedRow ]
            picked [ ^ picked ]
        ]
        """)
        let text = """
        {"format": 1, "owner": "STUITableOwner", "root": {"kind": "Window", "props": {"size": [360, 220], "title": "Table"}, "children": [
          {"kind": "TableView", "id": "table", "outlet": "table", "events": {"selectionChanged": "rowsChanged:"},
           "props": {"frame": [20, 20, 320, 180], "columns": ["Name", "Kind"], "anchors": ["left", "top", "right", "bottom"]}}]}}
        """
        do {
            let owner = ev(t, "tableOwner := STUITableOwner new")
            let ui = try STUILoader.instantiate(try STUIDocument.parse(text), baseDirectory: NSTemporaryDirectory(), owner: owner, interpreter: STalk.shared.interpreter)
            t.check(ui.warnings.isEmpty, "no warnings", ui.warnings.joined(separator: "; "))
            guard let table = ui.at("table") as? NSTableView else { t.fail("ui at: 'table' is not a table"); return }
            ui.show()
            t.pump(0.2)
            t.check(table.numberOfRows == 3, "rows from the Smalltalk data source", "\(table.numberOfRows)")
            t.check(table.tableColumns.map { $0.title } == ["Name", "Kind"], "columns from the file")
            let cell = table.preparedCell(atColumn: 1, row: 1)?.stringValue
            t.check(cell == "beta/Kind", "cell value from the owner", cell ?? "nil")
            t.check(ev(t, "tableOwner valueForKey: 'table'") === table, "table outlet is the NSTableView")
            table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
            t.check((ev(t, "tableOwner picked") as? NSNumber)?.intValue == 2, "selectionChanged event reached the owner")
            t.snapshot(ui.window, "loader-table")
        } catch { t.fail("table document failed: \(error)") }
    }
}
