import AppKit
import STalkCore
import STalkKit

/// GUI selftest scenarios of the IDE (see STSelfTest).
@MainActor
enum SelfTests {
    static var all: [STSelfTest.Scenario] {
        [
            .init("workspace-print", workspacePrint),
            .init("workspace-vars", workspaceVars),
            .init("workspace-error", workspaceError),
            .init("workspace-objc-exception", workspaceObjCException),
            .init("workspace-highlight", workspaceHighlight),
            .init("workspace-transcript", workspaceTranscript),
            .init("workspace-appkit", workspaceAppKit),
            .init("workspace-file", workspaceFile),
            .init("inspector-object", inspectorObject),
            .init("inspector-collection", inspectorCollection),
            .init("inspector-swift", inspectorSwift),
            .init("inspector-eval", inspectorEval),
            .init("inspector-throwing-property", inspectorThrowingProperty),
            .init("browser-class", browserClass),
            .init("tools-from-smalltalk", toolsFromSmalltalk),
        ] + stage3 + stage4 + packaging
            + builder2 + editor + debugger + debuggerAudit   // SelfTests+DebuggerAudit.swift (independent audit)
            + inspectorLive   // SelfTests+InspectorLive.swift (editing and live update)
            + packagesUI      // SelfTests+Packages.swift (stage 7: the Packages window and the outline)
    }

    /// Project opened from the command line (`STalkApp <dir>`), if any.
    static var launchProject: ProjectWindowController?

    // MARK: helpers

    static func workspace(_ t: STSelfTest, _ text: String) -> WorkspaceWindowController {
        let ws = STalk.shared.showWorkspace(text: text)
        ws.window?.makeKeyAndOrderFront(nil)
        t.pump(0.15)
        return ws
    }

    /// Puts the caret at the end of the given 1-based line (no selection).
    static func caret(_ ws: WorkspaceWindowController, line: Int) {
        let ns = ws.editor.string as NSString
        var loc = 0
        for _ in 1..<line { loc = NSMaxRange(ns.lineRange(for: NSRange(location: loc, length: 0))) }
        let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
        var end = NSMaxRange(lr)
        if end > loc, end <= ns.length, ns.character(at: end - 1) == 10 { end -= 1 }
        ws.editor.setSelectedRange(NSRange(location: end, length: 0))
    }

    static func selectedText(_ tv: NSTextView) -> String { (tv.string as NSString).substring(with: tv.selectedRange()) }

    // MARK: workspace

    static func workspacePrint(_ t: STSelfTest) {
        let ws = workspace(t, "3 + 4")
        caret(ws, line: 1)
        let ev = ws.editor.performPrintIt()
        t.check(ev?.error == nil, "3 + 4 evaluates without error", ev?.error?.report ?? "")
        t.check(ws.editor.string == "3 + 4 7", "editor contains '3 + 4 7'", "got '\(ws.editor.string)'")
        t.check(ws.editor.selectedRange() == NSRange(location: 6, length: 1) && selectedText(ws.editor) == "7", "the result is selected",
                "selection \(ws.editor.selectedRange())")
        t.snapshot(ws.window, "workspace-print")
        // Print it on an explicit selection inserts right after the selection.
        ws.editor.string = "(1 to: 3) collect: [:i | i * i]. 'unused'"
        ws.editor.undoManager?.removeAllActions()
        ws.editor.setSelectedRange(NSRange(location: 0, length: 31))
        ws.editor.performPrintIt()
        t.check(ws.editor.string == "(1 to: 3) collect: [:i | i * i] #(1 4 9). 'unused'", "Print it on a selection", "got '\(ws.editor.string)'")
        // Undo removes the inserted result.
        t.pump(0.1)
        ws.editor.undoManager?.undo()
        t.check(ws.editor.string == "(1 to: 3) collect: [:i | i * i]. 'unused'", "Undo removes the printed result", "got '\(ws.editor.string)'")
    }

    static func workspaceVars(_ t: STSelfTest) {
        let ws = workspace(t, "x := 10\nx * 2")
        caret(ws, line: 1)
        let e1 = ws.editor.performDoIt()
        t.check(e1?.error == nil && (e1?.value as? NSNumber)?.intValue == 10, "Do it 'x := 10'", e1?.error?.report ?? "")
        caret(ws, line: 2)
        let e2 = ws.editor.performPrintIt()
        t.check(e2?.error == nil && (e2?.value as? NSNumber)?.intValue == 20, "Print it 'x * 2' answers 20", e2?.error?.report ?? "")
        t.check(ws.editor.string == "x := 10\nx * 2 20", "editor shows the result", "got '\(ws.editor.string)'")
        t.check((STalk.shared.interpreter.workspaceValue("x") as? NSNumber)?.intValue == 10, "workspace variable x persists")
        // Variables are shared with later evaluations and other workspaces.
        let ws2 = workspace(t, "x + 1")
        caret(ws2, line: 1)
        t.check((ws2.editor.performPrintIt()?.value as? NSNumber)?.intValue == 11, "another workspace sees x")
        t.snapshot(ws.window, "workspace-vars")
    }

    static func workspaceError(_ t: STSelfTest) {
        let ws = workspace(t, "3 + 4.\nnil foo")
        caret(ws, line: 2)
        let ev = ws.editor.performDoIt()
        t.check(ev?.error is STMessageNotUnderstood, "nil foo raises MessageNotUnderstood", ev?.error?.fullDescription ?? "no error")
        let out = ws.output.plainText
        t.check(out.contains("MessageNotUnderstood: nil does not understand #foo"), "lower pane shows the error", out)
        t.check(out.contains("doIt (Workspace:1:5)"), "lower pane shows the Smalltalk backtrace", out)
        t.check(selectedText(ws.editor) == "foo" && ws.editor.selectedRange().location == 11, "editor selection is at the error",
                "selection \(ws.editor.selectedRange()) '\(selectedText(ws.editor))'")
        t.check(NSApp.isRunning, "app still running")
        t.snapshot(ws.window, "workspace-error")
        // A syntax error selects its position; evaluation keeps working afterwards.
        ws.editor.string = "3 + (4 * "
        ws.editor.setSelectedRange(NSRange(location: 9, length: 0))
        let se = ws.editor.performDoIt()
        t.check(se?.error is STSyntaxError, "syntax error reported", se?.error?.fullDescription ?? "none")
        ws.editor.string = "6 * 7"
        caret(ws, line: 1)
        t.check((ws.editor.performPrintIt()?.value as? NSNumber)?.intValue == 42, "evaluation works after errors")
        // An error inside a block run by ObjC (enumerate) reaches the workspace (pending unwind).
        ws.editor.string = "#(1 2 3) enumerateObjectsUsingBlock: [:o :i :s | o bar]"
        caret(ws, line: 1)
        let cb = ws.editor.performDoIt()
        t.check(cb?.error is STMessageNotUnderstood && ws.output.plainText.contains("does not understand #bar"),
                "error inside an ObjC callback is reported to the workspace", cb?.error?.fullDescription ?? "none")
    }

    static func workspaceObjCException(_ t: STSelfTest) {
        let ws = workspace(t, "#(1 2) objectAtIndex: 9")
        caret(ws, line: 1)
        let ev = ws.editor.performDoIt()
        t.check(ev?.error is STObjCException, "ObjC exception becomes an ObjCException error", ev?.error?.fullDescription ?? "none")
        t.check(ws.output.plainText.contains("NSRangeException"), "lower pane shows NSRangeException", ws.output.plainText)
        t.check(selectedText(ws.editor) == "objectAtIndex:", "editor selection at the failing send", "'\(selectedText(ws.editor))'")
        t.check(NSApp.isRunning, "no crash")
        t.snapshot(ws.window, "workspace-objc-exception")
    }

    static func workspaceHighlight(_ t: STSelfTest) {
        let text = "\"a comment\" 'a string' #aSymbol 42 at: self. ^ x := $c"
        let ws = workspace(t, text)
        ws.editor.highlightNow()
        let ns = text as NSString
        func color(_ s: String) -> NSColor? {
            let r = (ws.editor.string as NSString).range(of: s)
            guard r.location != NSNotFound else { return nil }
            return ws.editor.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: r.location + 1, effectiveRange: nil) as? NSColor
        }
        let probes = ["a comment", "a string", "aSymbol", "42", "at:", "self"]
        let colors = probes.map(color)
        t.check(colors.allSatisfy { $0 != nil }, "comment, string, symbol, number, keyword and pseudo-variable are coloured", "\(colors)")
        let distinct = Set(colors.compactMap { $0?.description })
        t.check(distinct.count == probes.count, "their colours are all different", "\(distinct.count) distinct of \(probes.count)")
        t.check(color("x :") == nil, "plain identifiers are not coloured")
        t.check(ws.editor.textStorage?.attribute(.foregroundColor, at: 2, effectiveRange: nil) as? NSColor != color("a comment"),
                "highlighting does not modify the text storage (temporary attributes)")
        t.snapshot(ws.window, "workspace-highlight")
        // Typing performance and undo with highlighting active.
        ws.editor.setSelectedRange(NSRange(location: ns.length, length: 0))
        let t0 = Date()
        for ch in " 'more text' \"and a comment\" 12345 #sym" { ws.editor.insertText(String(ch), replacementRange: ws.editor.selectedRange()) }
        t.pump(0.1)
        let ms = Date().timeIntervalSince(t0) * 1000
        t.check(ms < 1500, String(format: "typing 40 characters with re-highlighting took %.0f ms", ms))
        t.check(color("more text") != nil, "newly typed text is highlighted")
        ws.editor.undoManager?.undo()
        t.check(ws.editor.string.count < text.count + 40, "undo works after highlighting", "length \(ws.editor.string.count)")
    }

    static func workspaceTranscript(_ t: STSelfTest) {
        let ws = workspace(t, "Transcript showCr: 'hello'")
        caret(ws, line: 1)
        ws.editor.performDoIt()
        t.check(ws.output.plainText.contains("hello\n"), "Transcript output appears in the lower pane", ws.output.plainText)
        // Callback errors without an enclosing s-talk call go to errorHandler -> lower pane.
        ws.editor.string = "NSTimer scheduledTimerWithTimeInterval: 0.01 repeats: false block: [:tm | nil fromTimer]"
        caret(ws, line: 1)
        ws.editor.performDoIt()
        t.wait(2) { ws.output.plainText.contains("fromTimer") }
        t.check(ws.output.plainText.contains("nil does not understand #fromTimer"), "errorHandler output (timer callback) appears in the lower pane")
        STalk.shared.showTranscript()
        t.pump(0.1)
        let tw = STalk.shared.toolWindowControllers.compactMap { $0 as? TranscriptWindowController }.first
        t.check(tw?.output.plainText.contains("hello") == true, "Transcript window shows the history")
        t.snapshot(ws.window, "workspace-transcript")
        t.snapshot(tw?.window, "transcript-window")
    }

    static func workspaceAppKit(_ t: STSelfTest) {
        let code = """
        clicked := 0.
        win := NSWindow alloc initWithContentRect: (420@420 extent: 320@140) styleMask: 15 backing: 2 defer: false.
        win setTitle: 'Created from Smalltalk'.
        btn := NSButton new.
        btn setTitle: 'Press me'. btn setBezelStyle: 1.
        btn setFrame: (100@50 extent: 120@32).
        win contentView addSubview: btn.
        btn onAction: [:sender | clicked := clicked + 1. Transcript showCr: 'pressed ', sender title].
        win makeKeyAndOrderFront: nil.
        btn performClick: nil.
        clicked
        """
        let ws = workspace(t, code)
        ws.editor.setSelectedRange(NSRange(location: 0, length: (code as NSString).length))
        let ev = ws.editor.performPrintIt()
        t.check(ev?.error == nil, "AppKit code runs", ev?.error?.report ?? "")
        t.check((STalk.shared.interpreter.workspaceValue("clicked") as? NSNumber)?.intValue == 1, "the button's Smalltalk block ran")
        t.check(ws.output.plainText.contains("pressed Press me"), "block output in the Transcript pane")
        let win = STalk.shared.interpreter.workspaceValue("win") as? NSWindow
        t.check(win?.title == "Created from Smalltalk", "window created from Smalltalk")
        t.snapshot(win, "workspace-appkit-window")
        t.snapshot(ws.window, "workspace-appkit")
        // A click delivered by AppKit (no s-talk call on the stack) runs the block; errors go to the error pane.
        (STalk.shared.interpreter.workspaceValue("btn") as? NSButton)?.performClick(nil)
        t.check((STalk.shared.interpreter.workspaceValue("clicked") as? NSNumber)?.intValue == 2, "click from AppKit runs the block")
        ws.editor.string = "btn onAction: [:s | nil boom]. btn performClick: nil"
        caret(ws, line: 1)
        let e2 = ws.editor.performDoIt()
        t.check(e2?.error is STMessageNotUnderstood, "error in the action during performClick: is raised by performClick:", e2?.error?.fullDescription ?? "none")
        func boomCount() -> Int { ws.output.plainText.components(separatedBy: "nil does not understand #boom").count - 1 }
        let before = boomCount()
        (STalk.shared.interpreter.workspaceValue("btn") as? NSButton)?.performClick(nil)
        t.check(boomCount() == before + 1, "error in an AppKit-delivered action goes to the error handler (lower pane)", ws.output.plainText)
        ws.editor.string = "btn onAction: 3"
        caret(ws, line: 1)
        let e3 = ws.editor.performDoIt()
        t.check(e3?.error?.fullDescription.contains("onAction: expects a block") == true, "onAction: with a non-block is an error", e3?.error?.fullDescription ?? "none")
        win?.close()
    }

    static func workspaceFile(_ t: STSelfTest) {
        let ws = workspace(t, "\"saved\" 1 + 1.")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("stalk-selftest-\(getpid()).st")
        t.check(ws.save(to: url), "save workspace to a file")
        let ws2 = STalk.shared.showWorkspace(text: nil)
        t.check(ws2.load(from: url) && ws2.editor.string == "\"saved\" 1 + 1.", "open it in another workspace")
        t.check(ws2.window?.title == url.lastPathComponent, "window title is the file name")
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: inspector

    static func testWindow(_ title: String) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.title = title
        return w
    }

    static func inspectorObject(_ t: STSelfTest) {
        let target = testWindow("Inspector Test")
        let ic = STalk.shared.inspect(target)
        t.pump(0.2)
        let groups = ic.root.children.map { $0.name }
        t.check(groups.contains("Instance variables — NSWindow"), "ivar group for NSWindow", "\(groups)")
        t.check(groups.contains("Properties — NSWindow"), "property group for NSWindow", "\(groups)")
        if let ivars = ic.root.child(named: "Instance variables — NSWindow") {
            let kids = ic.expand(ivars)
            t.check(kids.count > 3 && kids.contains { !$0.valueText.isEmpty }, "ivar rows with values (\(kids.count))")
            if let frame = kids.first(where: { $0.name == "_frame" }) { t.check(frame.valueText.contains("extent:"), "_frame ivar shows a rect", frame.valueText) }
        }
        if let props = ic.root.child(named: "Properties — NSWindow") {
            let kids = ic.expand(props)
            let title = kids.first { $0.name == "title" }
            t.check(title?.valueText == "'Inspector Test'", "title property value", title?.valueText ?? "missing")
            if let cv = kids.first(where: { $0.name == "contentView" }) {
                let sub = ic.expand(cv)
                t.check(!sub.isEmpty, "expanding contentView shows its children (\(sub.count))")
                // Double-click on a row opens a new inspector on that value.
                let row = ic.outline.row(forItem: cv)
                ic.outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                let before = STalk.shared.toolWindowControllers.count
                ic.openSelectedRow()
                let newest = STalk.shared.toolWindowControllers.last as? InspectorWindowController
                t.check(STalk.shared.toolWindowControllers.count == before + 1 && newest?.object === target.contentView,
                        "opening a row inspects its value")
                newest?.window?.close()
            } else { t.fail("contentView property missing") }
        }
        t.check(ic.outline.numberOfRows > 10, "outline has rows (\(ic.outline.numberOfRows))")
        let clip = ic.outline.enclosingScrollView?.contentView.bounds.width ?? 0
        let colsRight = ic.outline.rect(ofColumn: ic.outline.numberOfColumns - 1).maxX
        t.check(colsRight <= clip + 1, "columns fit the visible width (columns end at \(Int(colsRight)), visible \(Int(clip)))")
        ic.window?.makeKeyAndOrderFront(nil)
        t.snapshot(ic.window, "inspector-object")
    }

    static func inspectorCollection(_ t: STSelfTest) {
        let v = try? STalk.shared.evaluate("#{ #a -> #(1 2 3). #b -> 'two' }")
        let ic = STalk.shared.inspect(v)
        t.pump(0.1)
        let keys = ic.root.children.map { $0.name }
        t.check(keys == ["#a", "#b"], "dictionary keys", "\(keys)")
        if let a = ic.root.child(named: "#a") {
            let els = ic.expand(a)
            t.check(els.map { $0.name } == ["[0]", "[1]", "[2]"] && els.map { $0.valueText } == ["1", "2", "3"], "array elements",
                    "\(els.map { "\($0.name)=\($0.valueText)" })")
        } else { t.fail("#a missing") }
        t.snapshot(ic.window, "inspector-collection")
    }

    static func inspectorSwift(_ t: STSelfTest) {
        let emp = SwiftEmployee()
        let ic = STalk.shared.inspect(emp)
        t.pump(0.1)
        guard let mirror = ic.root.child(named: "Swift properties (Mirror)") else { t.fail("no Mirror group: \(ic.root.children.map { $0.name })"); return }
        let kids = ic.expand(mirror)
        t.check(kids.map { $0.name } == ["person", "salary"], "Mirror children of SwiftEmployee", "\(kids.map { $0.name })")
        if let p = kids.first(where: { $0.name == "person" }) {
            let pk = ic.expand(p)
            let m = pk.first { $0.name.hasPrefix("Swift") }.map { ic.expand($0) } ?? pk
            let names = m.map { $0.name }
            t.check(names == ["name", "age", "tags", "address", "secret"], "non-@objc properties of SwiftPerson", "\(names)")
            t.check(m.first { $0.name == "name" }?.valueText == "'Ada'", "name value")
            t.check(m.first { $0.name == "age" }?.valueText == "36", "age value")
            if let addr = m.first(where: { $0.name == "address" }) {
                let ak = ic.expand(addr)
                t.check(ak.first { $0.name == "city" }?.valueText == "'London'", "struct members via Mirror", "\(ak.map { "\($0.name)=\($0.valueText)" })")
            }
        }
        t.snapshot(ic.window, "inspector-swift")
    }

    static func inspectorEval(_ t: STSelfTest) {
        let target = testWindow("Eval Target")
        let ic = STalk.shared.inspect(target)
        t.pump(0.1)
        ic.evalView.string = "self title"
        ic.evalView.setSelectedRange(NSRange(location: 10, length: 0))
        let ev = ic.evalView.performPrintIt()
        t.check(ev?.error == nil && ic.evalView.string == "self title 'Eval Target'", "self title in the eval pane", "got '\(ic.evalView.string)'")
        t.check(selectedText(ic.evalView) == "'Eval Target'", "result selected")
        ic.evalView.string = "self frame size width"
        ic.evalView.setSelectedRange(NSRange(location: 0, length: 0))
        t.check((ic.evalView.performDoIt()?.value as? NSNumber)?.intValue == 300, "self frame size width = 300")
        ic.evalView.string = "self fooBar"
        ic.evalView.setSelectedRange(NSRange(location: 0, length: 0))
        _ = ic.evalView.performDoIt()
        t.check(ic.statusLabel.stringValue.contains("fooBar"), "eval errors shown in the inspector", ic.statusLabel.stringValue)
        t.snapshot(ic.window, "inspector-eval")
    }

    static func inspectorThrowingProperty(_ t: STSelfTest) {
        guard let cls = NSClassFromString("STThrowingPropertyTestObject") as? NSObject.Type else { t.fail("test class missing"); return }
        let obj = cls.init()
        let ic = STalk.shared.inspect(obj)
        t.pump(0.1)
        guard let g = ic.root.child(named: "Properties — STThrowingPropertyTestObject") else { t.fail("no properties group: \(ic.root.children.map { $0.name })"); return }
        let kids = ic.expand(g)
        let boom = kids.first { $0.name == "boom" }
        t.check(boom?.valueText.hasPrefix("<error:") == true && boom?.valueText.contains("getter boom always raises") == true,
                "throwing getter shows <error: …>", boom?.valueText ?? "missing")
        t.check(kids.first { $0.name == "fine" }?.valueText == "42", "other properties still readable")
        t.check(kids.first { $0.name == "label" }?.valueText == "'still readable'", "string property readable")
        t.check(NSApp.isRunning, "no crash")
        t.snapshot(ic.window, "inspector-throwing-property")
    }

    // MARK: browser

    static func browserClass(_ t: STSelfTest) {
        let t0 = Date()
        let b = STalk.shared.browse(nil)
        // The main thread must stay responsive while the class list loads in the background.
        var ticks = 0
        let timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in ticks += 1 }
        let loaded = t.wait(30) { b.isLoaded }
        timer.invalidate()
        let secs = Date().timeIntervalSince(t0)
        t.check(loaded, String(format: "class list loaded in %.2f s", secs))
        t.check(secs < 0.3 || ticks > 2, "UI responsive while loading (\(ticks) timer ticks)")
        t.check(b.visibleClassNames.count > 1000, "full class list (\(b.visibleClassNames.count) classes)")
        t.check(b.select(className: "NSString"), "select NSString")
        t.check(b.visibleMethodSelectors.contains("length"), "NSString instance methods include length")
        b.select(method: "length")
        t.check(b.detailText.contains("- (NSUInteger)length"), "readable signature for length", String(b.detailText.prefix(200)))
        t.check(b.detailText.contains("superclass chain: NSString → NSObject"), "superclass chain shown")
        t.check(b.detailText.contains("NSCopying"), "protocols shown")
        t.check(b.detailText.contains("@property (readonly) NSUInteger length;") || b.detailText.contains("length;"), "properties shown")
        b.showClassSide(true)
        b.select(method: "stringWithFormat:")
        t.check(b.detailText.contains("+ (id)stringWithFormat:(id)..."), "variadic class method signature", String(b.detailText.prefix(120)))
        b.window?.makeKeyAndOrderFront(nil)
        b.showClassSide(false)
        b.select(method: "length")
        t.snapshot(b.window, "browser-class")
        b.select(className: "NSWindow")
        b.methodFilter.stringValue = "frame"
        b.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: b.methodFilter))
        t.check(b.visibleMethodSelectors.contains("frame") && !b.visibleMethodSelectors.contains("title"), "method filter")
        b.select(method: "frame")
        t.check(b.detailText.contains("- (NSRect)frame"), "struct return decoded as NSRect")
        b.select(method: "setFrame:display:")
        t.check(b.detailText.contains("- (void)setFrame:(NSRect) display:(BOOL)"), "multi-keyword signature", String(b.detailText.prefix(120)))
        b.searchClasses("NSMutableArray")
        t.check(b.visibleClassNames.first == "NSMutableArray", "search finds NSMutableArray first", "\(b.visibleClassNames.prefix(3))")
        t.snapshot(b.window, "browser-search")
        let b2 = STalk.shared.browse(NSView())
        t.wait(30) { b2.isLoaded }
        t.pump(0.1)
        t.check(b2.window?.title == "Class Browser — NSView", "browse: an object selects its class", b2.window?.title ?? "")
    }

    // MARK: tools from Smalltalk

    static func toolsFromSmalltalk(_ t: STSelfTest) {
        let n0 = STalk.shared.toolWindowControllers.count
        _ = try? STalk.shared.evaluate("sys inspect: 3 @ 4")
        t.check((STalk.shared.toolWindowControllers.last as? InspectorWindowController)?.root.valueText == "3@4", "sys inspect:")
        _ = try? STalk.shared.evaluate("#(1 2) inspect")
        t.check((STalk.shared.toolWindowControllers.last as? InspectorWindowController)?.root.children.count == 2, "obj inspect")
        _ = try? STalk.shared.evaluate("sys browse: NSArray")
        t.check(STalk.shared.toolWindowControllers.last is ClassBrowserWindowController, "sys browse:")
        _ = try? STalk.shared.evaluate("sys showWorkspace")
        t.check(STalk.shared.toolWindowControllers.last is WorkspaceWindowController, "sys showWorkspace")
        t.check(STalk.shared.toolWindowControllers.count == n0 + 4, "four tool windows opened")
        let nilInspect = try? STalk.shared.evaluate("nil inspect")
        t.check(nilInspect == nil && (STalk.shared.toolWindowControllers.last as? InspectorWindowController)?.root.valueText == "nil", "nil inspect")
        t.pump(0.3)
    }
}
