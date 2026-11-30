import AppKit
import STalkCore
import STalkKit

/// Stage 3 GUI selftests: Smalltalk-defined classes in AppKit, the project editor, nib loading, interrupts.
@MainActor
extension SelfTests {
    static var stage3: [STSelfTest.Scenario] {
        [
            .init("class-drawrect", classDrawRect),
            .init("class-table", classTable),
            .init("class-live-update", classLiveUpdate),
            .init("class-mouse", classMouse),
            .init("project-editor", projectEditor),
            .init("project-watch", projectWatch),
            .init("project-arg", projectArg),
            .init("project-collision", projectCollision),
            .init("nib-load", nibLoad),
            .init("browser-smalltalk-class", browserSmalltalkClass),
            .init("inspector-slots", inspectorSlots),
            .init("interrupt-key", interruptKey),
        ]
    }

    // MARK: helpers

    /// Evaluates Smalltalk; a failure is reported as a failed check and answers nil.
    @discardableResult
    static func ev(_ t: STSelfTest, _ code: String, _ what: String = "") -> AnyObject? {
        do { return try STalk.shared.evaluate(code) as AnyObject? } catch let e as STError {
            t.fail("evaluation failed\(what.isEmpty ? "" : " (\(what))"): \(e.report)")
        } catch { t.fail("evaluation failed: \(error)") }
        return nil
    }

    static func pixel(_ view: NSView, x: CGFloat? = nil, y: CGFloat? = nil) -> NSColor? {
        view.display()
        // Render into an sRGB bitmap so that the colours compare with the sRGB values used by the Smalltalk code.
        let w = Int(view.bounds.width), h = Int(view.bounds.height)
        guard w > 0, h > 0, let raw = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let rep = raw.retagging(with: .sRGB) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        let px = Int((x ?? view.bounds.midX) / max(view.bounds.width, 1) * CGFloat(rep.pixelsWide))
        // Bitmap rows go top-down.
        let yy = y ?? view.bounds.midY
        let py = Int((view.isFlipped ? yy : view.bounds.height - yy) / max(view.bounds.height, 1) * CGFloat(rep.pixelsHigh))
        return rep.colorAt(x: min(max(px, 0), rep.pixelsWide - 1), y: min(max(py, 0), rep.pixelsHigh - 1))?.usingColorSpace(.sRGB)
    }

    /// Colour comparison with room for colour management (generic/display RGB vs sRGB shifts components by ~0.1).
    static func near(_ c: NSColor?, _ r: CGFloat, _ g: CGFloat, _ b: CGFloat, tol: CGFloat = 0.15) -> Bool {
        guard let c = c else { return false }
        return abs(c.redComponent - r) < tol && abs(c.greenComponent - g) < tol && abs(c.blueComponent - b) < tol
    }

    static func describe(_ c: NSColor?) -> String {
        guard let c = c else { return "no colour" }
        return String(format: "rgb(%.2f, %.2f, %.2f)", c.redComponent, c.greenComponent, c.blueComponent)
    }

    /// A copy of an example directory in a fresh temporary directory.
    static func copyExample(_ name: String) -> String? {
        let src = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("Examples/\(name)")
        let dst = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-selftest-\(name)-\(getpid())-\(Int(Date().timeIntervalSince1970 * 1000) % 100000)")
        try? FileManager.default.removeItem(atPath: dst)
        do { try FileManager.default.copyItem(atPath: src, toPath: dst) } catch { return nil }
        return dst
    }

    static func writeFile(_ path: String, _ text: String) { try? text.write(toFile: path, atomically: true, encoding: .utf8) }

    // MARK: classes in AppKit

    static func classDrawRect(_ t: STSelfTest) {
        ev(t, """
        NSView subclass: STRedView [
            drawRect: dirtyRect [
                (NSColor colorWithSRGBRed: 0.9 green: 0.1 blue: 0.1 alpha: 1) setFill.
                NSBezierPath fillRect: self bounds
            ]
        ]
        """)
        guard let w = ev(t, """
            | w |
            w := NSWindow alloc initWithContentRect: (300@300 extent: 240@160) styleMask: 15 backing: 2 defer: false.
            w setTitle: 'drawRect: in Smalltalk'. w setReleasedWhenClosed: false.
            w setContentView: (STRedView alloc initWithFrame: (0@0 extent: 240@160)).
            w makeKeyAndOrderFront: nil.
            w
            """) as? NSWindow, let view = w.contentView else { t.fail("no window"); return }
        t.pump(0.1)
        t.check(NSStringFromClass(type(of: view)) == "STRedView", "content view is the Smalltalk class STRedView")
        let c = pixel(view)
        t.check(near(c, 0.9, 0.1, 0.1), "centre pixel is the colour filled by the Smalltalk drawRect:", describe(c))
        t.snapshot(w, "class-drawrect")
        let cDark = pixel(view)
        t.check(near(cDark, 0.9, 0.1, 0.1), "same colour after the dark-appearance snapshot", describe(cDark))
        w.close()
    }

    static func classTable(_ t: STSelfTest) {
        let path = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("Examples/17_TableDemo/TableDemo.st")
        ev(t, "sys fileIn: '\(path)'")
        guard let demo = ev(t, "TableDemo new open") else { return }
        t.pump(0.2)
        guard let table = (try? STalk.shared.interpreter.send(demo, "table", [])) as? NSTableView,
              let window = (try? STalk.shared.interpreter.send(demo, "window", [])) as? NSWindow else { t.fail("no table"); return }
        t.check(table.numberOfRows == 8, "table shows 8 rows from numberOfRowsInTableView: (Smalltalk, NSInteger result)", "\(table.numberOfRows)")
        let cell = table.preparedCell(atColumn: 0, row: 2)?.stringValue
        t.check(cell == "3. Charlie", "row 2 shows the text from tableView:objectValueForTableColumn:row:", cell ?? "nil")
        t.check(table.delegate?.tableView?(table, shouldSelectRow: 1) == false && table.delegate?.tableView?(table, shouldSelectRow: 2) == true,
                "delegate method (BOOL result) called through the NSTableViewDelegate protocol")
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
        ev(t, "(Smalltalk at: #TheTableDemo put: nil). nil")
        STalk.shared.setGlobal("demo", value: demo)
        ev(t, "demo addRow: '9. India'")
        t.check(table.numberOfRows == 9 && table.preparedCell(atColumn: 0, row: 8)?.stringValue == "9. India", "a row added from Smalltalk appears after reloadData")
        t.snapshot(window, "class-table")
        window.close()
    }

    static func classLiveUpdate(_ t: STSelfTest) {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-live-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let file = (dir as NSString).appendingPathComponent("STLiveView.st")
        func source(_ r: Double, _ g: Double, _ b: Double, _ label: String) -> String {
            """
            NSView subclass: STLiveView [
                | clicks |
                fillColor [ ^ NSColor colorWithSRGBRed: \(r) green: \(g) blue: \(b) alpha: 1 ]
                drawRect: dirtyRect [ self fillColor setFill. NSBezierPath fillRect: self bounds ]
                clickLabel [ ^ '\(label)' ]
                mouseDown: event [ clicks := (clicks ifNil: [0]) + 1. self window setTitle: self clickLabel , ' ' , clicks printString ]
            ]
            """
        }
        writeFile(file, source(0.1, 0.2, 0.9, "blue"))
        ev(t, "sys fileIn: '\(file)'")
        guard let w = ev(t, """
            | w |
            w := NSWindow alloc initWithContentRect: (320@320 extent: 220@140) styleMask: 15 backing: 2 defer: false.
            w setReleasedWhenClosed: false. w setTitle: 'live'.
            w setContentView: (STLiveView alloc initWithFrame: (0@0 extent: 220@140)).
            w makeKeyAndOrderFront: nil. w
            """) as? NSWindow, let view = w.contentView else { t.fail("no window"); return }
        t.pump(0.1)
        let before = pixel(view)
        t.check(near(before, 0.1, 0.2, 0.9), "draws blue before the change", describe(before))
        let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 50, y: 50), modifierFlags: [], timestamp: 0,
                                       windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        view.mouseDown(with: click)
        t.check(w.title == "blue 1", "click handled by the old method", w.title)
        t.snapshot(w, "class-live-update-before")
        // Redefine with the window open: same view object, new behaviour.
        let identity = ObjectIdentifier(view)
        writeFile(file, source(0.1, 0.8, 0.2, "green"))
        ev(t, "sys fileIn: '\(file)'")
        view.needsDisplay = true
        t.pump(0.1)
        let after = pixel(view)
        t.check(ObjectIdentifier(w.contentView!) == identity, "the view was not recreated")
        t.check(near(after, 0.1, 0.8, 0.2), "next draw uses the new drawRect: colour (green)", describe(after))
        view.mouseDown(with: click)
        t.check(w.title == "green 2", "next click uses the new method and keeps the instance variable", w.title)
        t.snapshot(w, "class-live-update")
        w.close()
    }

    static func classMouse(_ t: STSelfTest) {
        let path = (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent("Examples/18_DrawDemo/DrawView.st")
        ev(t, "sys fileIn: '\(path)'")
        guard let w = ev(t, """
            | w |
            w := NSWindow alloc initWithContentRect: (340@340 extent: 300@200) styleMask: 15 backing: 2 defer: false.
            w setReleasedWhenClosed: false. w setTitle: 'mouseDown: in Smalltalk'.
            w setContentView: (DrawView alloc initWithFrame: (0@0 extent: 300@200)).
            w makeKeyAndOrderFront: nil. w
            """) as? NSWindow, let view = w.contentView else { t.fail("no window"); return }
        t.pump(0.1)
        let e1 = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 60, y: 50), modifierFlags: [], timestamp: 0,
                                    windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        view.mouseDown(with: e1)
        STalk.shared.setGlobal("drawView", value: view)
        let p1 = ev(t, "drawView dots last")
        t.check(STalk.shared.interpreter.printString(p1) == "60@50", "mouseDown: ran in Smalltalk and read locationInWindow", STalk.shared.interpreter.printString(p1))
        // Delivered by AppKit: the window hit-tests and sends mouseDown: to the Smalltalk view.
        let e2 = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 200, y: 120), modifierFlags: [], timestamp: 0,
                                    windowNumber: w.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 1)!
        w.sendEvent(e2)
        let up = NSEvent.mouseEvent(with: .leftMouseUp, location: NSPoint(x: 200, y: 120), modifierFlags: [], timestamp: 0,
                                    windowNumber: w.windowNumber, context: nil, eventNumber: 3, clickCount: 1, pressure: 0)!
        w.sendEvent(up)
        let n = (ev(t, "drawView dots size") as? NSNumber)?.intValue
        t.check(n == 2, "NSWindow sendEvent: delivered the click to the Smalltalk mouseDown:", "dots \(n ?? -1)")
        let dot = pixel(view, x: 200, y: 120)
        t.check(near(dot, 1, 1, 1, tol: 0.1), "a white dot is drawn where the mouse went down", describe(dot))
        t.snapshot(w, "class-mouse")
        w.close()
    }

    // MARK: project editor

    static func projectEditor(_ t: STSelfTest) {
        guard let dir = copyExample("12_Counter") else { t.fail("could not copy Examples/12_Counter"); return }
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        let lines = pw.outlineLines
        t.check(lines.contains("CounterController.st") && lines.contains("  CounterController") && lines.contains("    increment:")
                && lines.contains("    step") && lines.contains("main.st"), "outline lists the file, the class and its methods", "\(lines)")
        guard let counter = STalk.shared.interpreter.globals["TheCounter"]?.value else { t.fail("main.st did not create TheCounter"); return }
        STalk.shared.setGlobal("counter", value: counter)
        func click() -> String {
            let v = ev(t, "counter button performClick: nil. counter label stringValue")
            return STalk.shared.interpreter.displayString(v)
        }
        t.check(click() == "1", "the Counter button increments by 1 (main.st opened the window)")
        // Selecting a method selects its source.
        t.check(pw.selectMethod("increment:"), "select increment: in the outline")
        let sel = (pw.editor.string as NSString).substring(with: pw.editor.selectedRange())
        t.check(sel.hasPrefix("increment: sender [") && sel.hasSuffix("]"), "editor selection is the method source", sel)
        // Edit and Accept.
        let text = pw.editor.string
        let r = (text as NSString).range(of: "step [ ^ 1 ]")
        t.check(r.location != NSNotFound, "template contains 'step [ ^ 1 ]'")
        pw.editor.setSelectedRange(r)
        pw.editor.insertText("step [ ^ 10 ]", replacementRange: r)
        t.check(pw.isDirty, "editing marks the file as modified")
        let err = pw.accept()
        t.check(err == nil, "Accept succeeds", err?.report ?? "")
        t.check(!pw.isDirty, "Accept saves the file")
        let saved = (try? String(contentsOfFile: (dir as NSString).appendingPathComponent("CounterController.st"), encoding: .utf8)) ?? ""
        t.check(saved.contains("step [ ^ 10 ]"), "file on disk has the edit")
        t.check(click() == "11", "the same counter now increments by 10 (live)")
        t.snapshot(pw.window, "project-editor")
        // A syntax error: shown below with the position selected; old behaviour keeps working.
        let r2 = (pw.editor.string as NSString).range(of: "step [ ^ 10 ]")
        pw.editor.insertText("step [ ^ 10 + ]", replacementRange: r2)
        let err2 = pw.accept()
        t.check(err2 is STSyntaxError, "Accept reports the syntax error", err2?.fullDescription ?? "none")
        t.check(pw.output.plainText.contains("CounterController.st line"), "error appears in the lower pane with file and line", pw.output.plainText)
        let ns = pw.editor.string as NSString
        let errLoc = ns.range(of: "step [ ^ 10 + ]").location + 14
        t.check(pw.editor.selectedRange().location == errLoc, "the error position (the ']' after '+') is selected",
                "selection \(pw.editor.selectedRange()) expected location \(errLoc)")
        t.check(pw.outlineLines.contains { $0.contains("(syntax error)") }, "outline marks the file")
        t.check(click() == "21", "the previous definition still works after the failed Accept")
        t.snapshot(pw.window, "project-editor-error")
        // New Class… from the template.
        if let path = pw.createClass(named: "STNewThing") {
            t.check(FileManager.default.fileExists(atPath: path) && NSClassFromString("STNewThing") != nil, "New Class creates the file and the class")
            t.check(pw.currentFile == (path as NSString).resolvingSymlinksInPath, "the new file is shown")
        } else { t.fail("New Class failed: \(pw.output.plainText)") }
        (counter as? NSObject).flatMap { try? STalk.shared.interpreter.send($0, "window", []) as? NSWindow }?.close()
    }

    static func projectWatch(_ t: STSelfTest) {
        guard let dir = copyExample("12_Counter") else { t.fail("could not copy Examples/12_Counter"); return }
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        t.check(pw.project.isWatching, "project watches its directory")
        guard let counter = STalk.shared.interpreter.globals["TheCounter"]?.value else { t.fail("no TheCounter"); return }
        STalk.shared.setGlobal("counter", value: counter)
        let file = (dir as NSString).appendingPathComponent("CounterController.st")
        pw.open(file: file, select: nil)
        let disk = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        let changed = disk.replacingOccurrences(of: "step [ ^ 1 ]", with: "step [ ^ 5 ]")
        // An external editor writes the file.
        writeFile(file, changed)
        let reloaded = t.wait(6) { (STalk.shared.interpreter.printString(try? STalk.shared.interpreter.evaluate("counter step"))) == "5" }
        t.check(reloaded, "the watcher reloaded the changed file (counter step = 5)")
        t.wait(1) { pw.editor.string == changed }
        t.check(pw.editor.string == changed && !pw.isDirty, "the open editor shows the new file contents")
        t.check(pw.output.plainText.contains("reloaded CounterController.st") || pw.output.plainText.contains("changed on disk"), "reload reported in the lower pane", pw.output.plainText)
        let v = ev(t, "counter button performClick: nil. counter count")
        t.check((v as? NSNumber)?.intValue == 5, "the running counter uses the new step")
        // Unsaved edits are not overwritten by external changes.
        pw.editor.insertText("\"local edit\" ", replacementRange: NSRange(location: 0, length: 0))
        let local = pw.editor.string
        writeFile(file, changed.replacingOccurrences(of: "step [ ^ 5 ]", with: "step [ ^ 7 ]"))
        t.wait(6) { (STalk.shared.interpreter.printString(try? STalk.shared.interpreter.evaluate("counter step"))) == "7" }
        t.check(pw.editor.string == local && pw.isDirty, "an editor with unsaved changes keeps them when the file changes on disk")
        t.snapshot(pw.window, "project-watch")
        (counter as? NSObject).flatMap { try? STalk.shared.interpreter.send($0, "window", []) as? NSWindow }?.close()
    }

    /// Two files defining one name (STAGE7-PACKAGES-DESIGN 8): shown in the lower pane at load and on Accept.
    static func projectCollision(_ t: STSelfTest) {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-selftest-collision-\(getpid())")
        try? FileManager.default.removeItem(atPath: dir)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        func path(_ f: String) -> String { (dir as NSString).appendingPathComponent(f) }
        writeFile(path("A.st"), "NSObject subclass: STColA [ who [ ^ 'A' ] ]\n")
        writeFile(path("B.st"), "NSObject subclass: STColB [ ]\n")
        writeFile(path("C1.st"), "NSObject subclass: STColDup [ ]\n")
        writeFile(path("C2.st"), "NSObject subclass: STColDup [ ]\n")
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        let text = pw.output.plainText
        t.check(text.contains("NameCollision: STColDup is defined in both C1.st:1 and C2.st:1"), "the load-time collision is in the lower pane", text)
        t.check(text.contains("1 error(s)"), "the load summary counts it", text)
        t.check(NSClassFromString("STColDup") == nil && NSClassFromString("STColA") != nil, "neither colliding file was loaded; the others were")
        // Accept a file that would define a class of another file: rejected, nothing applied, the name selected.
        pw.open(file: path("B.st"), select: nil)
        let edited = "NSObject subclass: STColB [ ]\nNSObject subclass: STColA [ who [ ^ 'B' ] ]\n"
        pw.editor.insertText(edited, replacementRange: NSRange(location: 0, length: (pw.editor.string as NSString).length))
        let err = pw.accept()
        t.check(err is STNameCollision, "Accept reports the collision", err?.fullDescription ?? "none")
        t.check(pw.output.plainText.contains("STColA is defined in both A.st:1 and B.st:2; remove it from A.st and save A.st first"),
                "the message names both places and what to do", pw.output.plainText)
        t.check(selectedText(pw.editor) == "STColA" && pw.editor.selectedRange().location == (edited as NSString).range(of: "STColA").location,
                "the class name in the accepted file is selected", "\(pw.editor.selectedRange())")
        t.check(STalk.shared.interpreter.printString(ev(t, "STColA new who")) == "'A'", "the definition from A.st is kept")
        t.snapshot(pw.window, "project-collision")
        pw.window?.close()
    }

    static func projectArg(_ t: STSelfTest) {
        guard let pw = launchProject else {
            t.skip("STalkApp was not started with a project directory (run: STalkApp Examples/12_Counter --selftest project-arg)")
            return
        }
        t.check(pw.outlineLines.contains("main.st"), "the project given on the command line was opened", "\(pw.outlineLines)")
        t.check(STalk.shared.interpreter.globals["TheCounter"] != nil || STalk.shared.interpreter.globals["TheTable"] != nil
                || STalk.shared.interpreter.globals["TheDrawWindow"] != nil, "its main.st ran")
        t.snapshot(pw.window, "project-arg")
    }

    // MARK: nib

    static let xib = """
    <?xml version="1.0" encoding="UTF-8"?>
    <document type="com.apple.InterfaceBuilder3.Cocoa.XIB" version="3.0" toolsVersion="23504" targetRuntime="MacOSX.Cocoa" propertyAccessControl="none" useAutolayout="NO">
        <dependencies>
            <plugIn identifier="com.apple.InterfaceBuilder.CocoaPlugin" version="23504"/>
        </dependencies>
        <objects>
            <customObject id="-2" userLabel="File's Owner" customClass="STNibOwner">
                <connections>
                    <outlet property="label" destination="lbl-01-aaa" id="out-01-aaa"/>
                </connections>
            </customObject>
            <customObject id="-1" userLabel="First Responder" customClass="FirstResponder"/>
            <customObject id="-3" userLabel="Application" customClass="NSObject"/>
            <window title="Nib Test" allowsToolTipsWhenApplicationIsInactive="NO" autorecalculatesKeyViewLoop="NO" releasedWhenClosed="NO" animationBehavior="default" id="win-01-aaa">
                <windowStyleMask key="styleMask" titled="YES" closable="YES"/>
                <rect key="contentRect" x="200" y="200" width="300" height="120"/>
                <rect key="screenRect" x="0.0" y="0.0" width="1920" height="1080"/>
                <view key="contentView" id="cv-01-aaa">
                    <rect key="frame" x="0.0" y="0.0" width="300" height="120"/>
                    <autoresizingMask key="autoresizingMask"/>
                    <subviews>
                        <textField horizontalHuggingPriority="251" verticalHuggingPriority="750" id="lbl-01-aaa">
                            <rect key="frame" x="18" y="70" width="264" height="24"/>
                            <autoresizingMask key="autoresizingMask" flexibleMaxX="YES" flexibleMinY="YES"/>
                            <textFieldCell key="cell" lineBreakMode="clipping" title="not clicked" id="lblc-01-aaa">
                                <font key="font" metaFont="system"/>
                                <color key="textColor" name="labelColor" catalog="System" colorSpace="catalog"/>
                                <color key="backgroundColor" name="textBackgroundColor" catalog="System" colorSpace="catalog"/>
                            </textFieldCell>
                        </textField>
                        <button verticalHuggingPriority="750" id="btn-01-aaa">
                            <rect key="frame" x="14" y="13" width="100" height="32"/>
                            <autoresizingMask key="autoresizingMask" flexibleMaxX="YES" flexibleMaxY="YES"/>
                            <buttonCell key="cell" type="push" title="+1" bezelStyle="rounded" alignment="center" borderStyle="border" imageScaling="proportionallyDown" inset="2" id="btnc-01-aaa">
                                <behavior key="behavior" pushIn="YES" lightByBackground="YES" lightByGray="YES"/>
                                <font key="font" metaFont="system"/>
                            </buttonCell>
                            <connections>
                                <action selector="increment:" target="-2" id="act-01-aaa"/>
                            </connections>
                        </button>
                    </subviews>
                </view>
            </window>
        </objects>
    </document>
    """

    static func nibLoad(_ t: STSelfTest) {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-nib-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = (dir as NSString).appendingPathComponent("NibTest.xib")
        writeFile(path, xib)
        ev(t, """
        NSObject subclass: STNibOwner [
            | label count |
            increment: sender [
                count := (count ifNil: [0]) + 1.
                label setStringValue: 'clicked ' , count printString
            ]
            label [ ^ label ]
            count [ ^ count ]
        ]
        """)
        // Can ibtool run here?
        do {
            _ = try NibLoaderProbe.compile(path)
        } catch {
            t.skip("ibtool could not compile the xib (\(error)) — this scenario was NOT verified")
            return
        }
        let owner = ev(t, "owner := STNibOwner new")
        guard let objs = ev(t, "sys loadNib: '\(path)' owner: owner") as? NSArray else { t.fail("loadNib answered no array"); return }
        let window = objs.compactMap { $0 as? NSWindow }.first
        t.check(window != nil, "top-level objects include the window (\(objs.count) objects)")
        let label = (try? STalk.shared.interpreter.send(owner, "label", [])) as? NSTextField
        t.check(label != nil && label?.stringValue == "not clicked", "outlet 'label' connected to the Smalltalk slot through KVC")
        let button = window?.contentView?.subviews.compactMap { $0 as? NSButton }.first
        t.check(button?.action == NSSelectorFromString("increment:") && (button?.target as AnyObject?) === owner, "button action targets the owner")
        window?.makeKeyAndOrderFront(nil)
        button?.performClick(nil)
        t.check(label?.stringValue == "clicked 1", "clicking the nib's button ran the Smalltalk action and changed the label through the outlet", label?.stringValue ?? "nil")
        // Through the responder machinery as AppKit sends it (one object argument, result ignored).
        NSApp.sendAction(NSSelectorFromString("increment:"), to: owner, from: button)
        t.check(label?.stringValue == "clicked 2", "NSApp sendAction:to:from: calls the Smalltalk method", label?.stringValue ?? "nil")
        t.snapshot(window, "nib-load")
        window?.close()
        // Errors: missing file.
        let e = (try? STalk.shared.evaluate("[sys loadNib: '/nonexistent/X.nib' owner: nil] on: Error do: [:e | e messageText]")) as? String
        t.check(e?.contains("nib not found") == true, "a missing nib is a Smalltalk error", e ?? "nil")
    }

    // MARK: browser and inspector

    static func browserSmalltalkClass(_ t: STSelfTest) {
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-browse-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let file = (dir as NSString).appendingPathComponent("STBrowsed.st")
        writeFile(file, """
        NSObject subclass: STBrowsed [
            "A class defined in Smalltalk, shown in the class browser."
            | name greeting |
            Instances := 0.
            greet [
                ^ 'Hello, ' , (name ifNil: ['world'])
            ]
            name: aString [ name := aString ]
            STBrowsed class >> named: aString [ ^ self new name: aString ]
        ]
        NSString extend [ stBrowsedShout [ ^ self uppercaseString ] ]
        """)
        ev(t, "sys fileIn: '\(file)'")
        let b = STalk.shared.browse(nil)
        let t0 = Date()
        let loaded = t.wait(30) { b.isLoaded }
        t.check(loaded, String(format: "class list loaded (%.1f s)", Date().timeIntervalSince(t0)))
        t.check(b.select(className: "STBrowsed"), "STBrowsed is listed")
        t.check(b.classTitle("STBrowsed")?.hasSuffix("◆") == true, "the Smalltalk-defined class is marked", b.classTitle("STBrowsed") ?? "nil")
        t.check(b.detailText.contains("defined in Smalltalk") && b.detailText.contains("instance variables: name greeting")
                && b.detailText.contains("A class defined in Smalltalk"), "class details: file, comment, instance variables", b.detailText)
        t.check(b.select(method: "greet"), "greet is listed")
        t.check(b.selectedSmalltalkMethod != nil, "greet is a Smalltalk method")
        t.check(b.detailText.contains("greet [\n        ^ 'Hello, ' , (name ifNil: ['world'])\n    ]"), "detail pane shows the method source", b.detailText)
        t.check(b.detailText.contains("STBrowsed.st:5"), "detail pane names the file and line")
        t.check(b.openButton.isEnabled, "Open in Editor is enabled")
        t.snapshot(b.window, "browser-smalltalk-class")
        if let pw = b.openSelectedInEditor() {
            t.pump(0.2)
            let sel = (pw.editor.string as NSString).substring(with: pw.editor.selectedRange())
            t.check(sel.hasPrefix("greet [") && pw.currentFile?.hasSuffix("STBrowsed.st") == true, "Open in Editor shows the file with the method selected", sel)
        } else { t.fail("Open in Editor did not open the project editor") }
        // Extension methods on an ObjC class are marked as well.
        b.select(className: "NSString")
        t.check(b.classTitle("NSString")?.hasSuffix("+") == true, "an ObjC class with Smalltalk extensions is marked '+'", b.classTitle("NSString") ?? "nil")
        t.check(b.select(method: "stBrowsedShout") && b.selectedSmalltalkMethod != nil, "the extension method is a Smalltalk method in the browser")
    }

    static func inspectorSlots(_ t: STSelfTest) {
        ev(t, """
        NSObject subclass: STInspected [
            | title count items |
            init [ super init. title := 'slots'. count := 3. items := {1. 2}. ^ self ]
        ]
        """)
        guard let obj = ev(t, "STInspected new") else { return }
        let ic = STalk.shared.inspect(obj)
        t.pump(0.2)
        let groups = ic.root.children.map { $0.name }
        t.check(groups.first == "Slots", "the inspector shows a Slots group first", "\(groups)")
        if let slots = ic.root.child(named: "Slots") {
            let kids = ic.expand(slots)
            t.check(kids.map { $0.name } == ["title", "count", "items"], "slot names in declaration order", "\(kids.map { $0.name })")
            t.check(kids.map { $0.valueText } == ["'slots'", "3", "#(1 2)"], "slot values", "\(kids.map { $0.valueText })")
            if let items = kids.last { t.check(ic.expand(items).count == 2, "a slot holding a collection expands") }
        }
        t.snapshot(ic.window, "inspector-slots")
    }

    // MARK: interrupt

    static func interruptKey(_ t: STSelfTest) {
        let ws = workspace(t, "log := NSMutableArray new.\n[[true] whileTrue: [n := 1]] ensure: [log add: #ensured]")
        caret(ws, line: 1)
        ws.editor.performDoIt()
        caret(ws, line: 2)
        let windowNumber = ws.window?.windowNumber ?? 0
        // From a background thread: a typed-ahead 'x', then ⌘. (posted into the app's event queue).
        Thread.detachNewThread {
            Thread.sleep(forTimeInterval: 0.6)
            let x = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                     windowNumber: windowNumber, context: nil, characters: "x", charactersIgnoringModifiers: "x", isARepeat: false, keyCode: 7)!
            let cmdPeriod = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: windowNumber, context: nil, characters: ".", charactersIgnoringModifiers: ".", isARepeat: false, keyCode: 47)!
            NSApp.postEvent(x, atStart: false)
            NSApp.postEvent(cmdPeriod, atStart: false)
        }
        let t0 = Date()
        let ev = ws.editor.performDoIt()
        let secs = Date().timeIntervalSince(t0)
        t.check(ev?.error is STInterrupted, "the infinite loop ended with Interrupted", ev?.error?.fullDescription ?? "no error")
        t.check(secs < 5, String(format: "interrupted %.2f s after starting (⌘. posted at 0.6 s)", secs))
        t.check(ws.output.plainText.contains("Interrupted"), "the interrupt is reported in the lower pane")
        let log = (try? STalk.shared.evaluate("log")) as? NSArray
        t.check(log?.count == 1, "ensure: block ran")
        // Only ⌘. was taken from the queue: the typed-ahead key is still there.
        let pending = NSApp.nextEvent(matching: .keyDown, until: Date(timeIntervalSinceNow: 0.2), inMode: .default, dequeue: true)
        t.check(pending?.charactersIgnoringModifiers == "x", "other queued key events stay queued", pending.map { "\($0.charactersIgnoringModifiers ?? "")" } ?? "none")
        // The UI is alive and evaluation works again.
        t.pump(0.2)
        ws.editor.string = "3 + 4"
        caret(ws, line: 1)
        let ev2 = ws.editor.performPrintIt()
        t.check(ev2?.error == nil && ws.editor.string == "3 + 4 7", "the workspace evaluates again afterwards")
        // Smalltalk ▸ Interrupt (⌘.) menu item exists.
        let item = NSApp.mainMenu?.item(withTitle: "Smalltalk")?.submenu?.item(withTitle: "Interrupt")
        t.check(item?.keyEquivalent == "." && item?.keyEquivalentModifierMask == .command, "Smalltalk ▸ Interrupt (⌘.) menu item")
        t.snapshot(ws.window, "interrupt-key")
    }
}

/// ibtool availability probe for the nib selftest.
@MainActor
enum NibLoaderProbe {
    static func compile(_ xib: String) throws -> String {
        let out = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-probe-\(getpid()).nib")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        p.arguments = ["ibtool", "--compile", out, xib]
        let pipe = Pipe()
        p.standardOutput = pipe; p.standardError = pipe
        try p.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        if p.terminationStatus != 0 { throw NSError(domain: "ibtool", code: Int(p.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(data: data, encoding: .utf8) ?? ""]) }
        return out
    }
}
