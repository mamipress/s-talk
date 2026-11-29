import AppKit
import STalkCore
import STalkKit

/// GUI selftests of the debugger (STAGE6-DEBUGGER-DESIGN 7.2). Each scenario enables the debugger itself
/// (selftests run without it) and drives the real window: button actions, the Return… sheet, value fields.
@MainActor
extension SelfTests {
    static var debugger: [STSelfTest.Scenario] {
        [
            .init("debugger-policy", debuggerPolicy),
            .init("debugger-window", debuggerWindow),
            .init("debugger-commands", debuggerCommands),
            .init("debugger-fix-continue", debuggerFixContinue),
            .init("debugger-eval", debuggerEval),
            .init("debugger-nested", debuggerNested),
            .init("debugger-suppressed", debuggerSuppressed),
            .init("debugger-accept-terminate", debuggerAcceptTerminate),
            .init("debugger-cannot-pause", debuggerCannotPause),
        ]
    }

    /// Enables the debugger for one scenario and restores the previous state. An unexpected pause fails and terminates.
    static func withDebugger(_ t: STSelfTest, _ body: (STDebuggerSession) throws -> Void) rethrows {
        let wasEnabled = STalk.shared.debuggerEnabled
        let savedOnError = STalk.shared.interpreter.debugOnError
        guard let s = STalk.shared.enableDebugger() else { t.fail("the debugger is not allowed"); return }
        STalk.shared.setDebugOnError(true, persist: false)
        let unexpected: (DebuggerWindowController) -> Void = { wc in
            t.fail("unexpected pause: \(wc.pause.summary)")
            wc.terminateCommand(nil)
        }
        s.onPause = unexpected
        defer {
            s.onPause = nil
            s.scriptedCommands = nil
            STalk.shared.interpreter.debugOnError = savedOnError
            if !wasEnabled { STalk.shared.disableDebugger() }
        }
        try body(s)
    }

    static func define(_ t: STSelfTest, _ source: String) {
        do { _ = try STalk.shared.evaluate(source) } catch { t.fail("definition failed: \(error)") }
    }

    /// printString of the value of `source` ("error" when it fails).
    static func value(_ source: String) -> String {
        do { return STalk.shared.interpreter.printString(try STalk.shared.evaluate(source) as AnyObject?) } catch { return "error" }
    }

    /// The text of the source view at the highlighted (executing) range.
    static func highlighted(_ wc: DebuggerWindowController) -> String {
        guard let r = wc.highlightedRange else { return "" }
        return (wc.sourceView.string as NSString).substring(with: r)
    }

    // MARK: 7.2-6 enabling

    static func debuggerPolicy(_ t: STSelfTest) {
        t.check(!STalk.shared.debuggerEnabled, "selftest runs start without the debugger")
        t.check(STalk.debuggerEnabledAtLaunch(arguments: ["STalkApp"], environment: [:]), "a normal launch enables it")
        t.check(!STalk.debuggerEnabledAtLaunch(arguments: ["STalkApp", "--selftest", "all"], environment: [:]), "--selftest does not")
        t.check(!STalk.debuggerEnabledAtLaunch(arguments: ["STalkApp"], environment: ["STALK_DEBUGGER": "0"]), "STALK_DEBUGGER=0 does not")
        t.check(STalk.debuggerEnabledAtLaunch(arguments: ["STalkApp"], environment: ["STALK_DEBUGGER": "1"]), "STALK_DEBUGGER=1 does")
        let I = STalk.shared.interpreter
        let savedOnError = I.debugOnError
        // Without the debugger: halt does nothing, errors are plain errors.
        t.check(value("self halt. 3") == "3", "halt does nothing without the debugger")
        t.check(value("sys debugOnError") == "false", "sys debugOnError is false")
        // sys debugOnError: true attaches the debugger (scripts of book/tools/shot.sh).
        _ = try? STalk.shared.evaluate("sys debugOnError: true")
        t.check(STalk.shared.debuggerEnabled && value("sys debugOnError") == "true", "sys debugOnError: true attaches the debugger")
        guard let s = STalk.shared.debugger else { t.fail("no session"); return }
        var reasons: [String] = []
        s.scriptedCommands = { p in reasons.append(p.summary); return .proceed }
        _ = try? STalk.shared.evaluate("1/0")
        _ = try? STalk.shared.evaluate("sys debugOnError: false")
        _ = try? STalk.shared.evaluate("nil foo")
        _ = try? STalk.shared.evaluate("self halt: 'still'")
        t.check(reasons == ["ZeroDivide: division by zero", "halt: still"], "errors pause only while debugging on error; halt always", "\(reasons)")
        // The menu item "Debug on Error" toggles and remembers the setting.
        let key = "STalkDebugOnError"
        let savedDefault = UserDefaults.standard.object(forKey: key)
        let smalltalk = NSApp.mainMenu?.item(withTitle: "Smalltalk")?.submenu
        if let item = smalltalk?.item(withTitle: "Debug on Error"), let action = item.action {
            smalltalk?.update()
            t.check(item.state == .off, "menu item unchecked while debugging on error is off")
            NSApp.sendAction(action, to: item.target, from: item)
            smalltalk?.update()
            t.check(item.state == .on && STalk.shared.debugOnError && UserDefaults.standard.bool(forKey: key), "choosing it turns debugging on error on (and remembers it)")
            NSApp.sendAction(action, to: item.target, from: item)
            smalltalk?.update()
            t.check(item.state == .off && !STalk.shared.debugOnError && UserDefaults.standard.object(forKey: key) as? Bool == false, "choosing it again turns it off")
        } else { t.fail("Smalltalk ▸ Debug on Error missing") }
        if let v = savedDefault { UserDefaults.standard.set(v, forKey: key) } else { UserDefaults.standard.removeObject(forKey: key) }
        // The Debug menu: keys, disabled without a debugger window.
        if let debug = NSApp.mainMenu?.item(withTitle: "Debug")?.submenu {
            debug.update()
            let keys = ["Proceed", "Restart", "Step Into", "Step Over", "Step Out"].map { title -> String in
                guard let i = debug.item(withTitle: title) else { return "\(title)?" }
                return "\(title)=\(i.keyEquivalentModifierMask.contains(.shift) ? "⇧" : "")\(i.keyEquivalent == "\r" ? "↩" : i.keyEquivalent)"
            }
            t.check(keys == ["Proceed=↩", "Restart=⇧r", "Step Into=⇧i", "Step Over=⇧j", "Step Out=⇧u"], "Debug menu keys", "\(keys)")
            t.check(debug.items.filter { !$0.isSeparatorItem }.allSatisfy { !$0.isEnabled }, "Debug menu disabled without a debugger window")
        } else { t.fail("Debug menu missing") }
        s.scriptedCommands = nil
        I.debugOnError = savedOnError
        STalk.shared.disableDebugger()
        t.check(!STalk.shared.debuggerEnabled, "disabled again")
    }

    // MARK: 7.2-1 the window

    static func debuggerWindow(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, """
            NSObject subclass: DbgWin [
                | count |
                run: n [ | t | t := n * 2. ^ #(1) collect: [:e | self inner: e + t] ]
                inner: x [ | y | y := x + 1. count := 3. ^ y foo ]
            ]
            """)
            let ws = workspace(t, "3 + 4.\nDbgWin new run: 5")
            caret(ws, line: 2)
            var paused = false
            s.onPause = { wc in
                paused = true
                t.check(wc.window?.isVisible == true, "the debugger window is shown")
                t.check(wc.pause.frames.map { $0.name } == ["DbgWin>>inner:", "[] in DbgWin>>run:", "DbgWin>>run:", "doIt"], "frames",
                        "\(wc.pause.frames.map { $0.name })")
                t.check(wc.framesTable.numberOfRows == 4 && wc.framesTable.selectedRow == 0, "frame list with the top frame selected")
                t.check(highlighted(wc) == "foo", "the executing send is highlighted in the source", "'\(highlighted(wc))'")
                let rows = wc.variableRows.map { "\($0.name)=\($0.value)" }
                t.check(rows.dropFirst() == ["x=11", "y=12", "count=3"] && rows.first?.hasPrefix("self=") == true, "variables of the top frame", "\(rows)")
                t.check(wc.statusLabel.stringValue.hasPrefix("MessageNotUnderstood: 12 does not understand #foo"), "status line", wc.statusLabel.stringValue)
                t.check(!wc.intoButton.isEnabled && !wc.overButton.isEnabled && wc.proceedButton.isEnabled && wc.restartButton.isEnabled,
                        "an error cannot be stepped; proceed and restart can be chosen")
                wc.selectFrame(1)
                let blockRows = wc.variableRows.map { "\($0.name)=\($0.value)" }
                t.check(blockRows.dropFirst() == ["e=1", "n=5", "t=10", "count=3"], "selecting the block frame shows its variables", "\(blockRows)")
                t.check(highlighted(wc) == "inner:", "and its position", "'\(highlighted(wc))'")
                wc.selectFrame(0)
                t.snapshot(wc.window, "debugger-window")
                wc.proceedButton.performClick(nil)
            }
            let ev = ws.editor.performDoIt()
            t.check(paused, "Do it with an error opened the debugger")
            t.check(ev?.error is STMessageNotUnderstood, "Proceed: the workspace gets the error", ev?.error?.fullDescription ?? "none")
            t.check(ws.output.plainText.contains("does not understand #foo") && ws.output.plainText.contains("DbgWin>>inner:"),
                    "Proceed: the error and backtrace are in the lower pane", ws.output.plainText)
            t.check(selectedText(ws.editor) == "run:", "Proceed: the failing place is selected", "'\(selectedText(ws.editor))'")
            t.check(s.windows.isEmpty, "the debugger window is gone")
        }
    }

    // MARK: 7.2-2 commands

    static func debuggerCommands(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, """
            Smalltalk at: #DbgDivisor put: 0.
            NSObject subclass: DbgCmd [
                total: n [ ^ (self part: n) + 1 ]
                part: n [ ^ n / DbgDivisor ]
                stepper [ | a |
                    self halt.
                    a := self two.
                    a := a + 1.
                    ^ a ]
                two [ | b |
                    b := 2.
                    ^ b ]
            ]
            """)
            let ws = workspace(t, "DbgCmd new total: 5")
            @MainActor func printIt() -> CodeEvaluation? {
                ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
                return ws.editor.performPrintIt()
            }
            // Restart after fixing the cause in the evaluation pane.
            s.onPause = { wc in
                wc.evalView.string = "Smalltalk at: #DbgDivisor put: 5"
                wc.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                wc.evalView.performDoIt()
                wc.selectFrame(0)
                wc.restartButton.performClick(nil)
            }
            var ev = printIt()
            t.check(ev?.error == nil && ws.editor.string == "DbgCmd new total: 5 2", "Restart: Print it shows the result of the restarted frame", ws.editor.string)
            // Return… with the sheet.
            define(t, "Smalltalk at: #DbgDivisor put: 0")
            var sheetSeen = false
            s.onPause = { wc in
                wc.selectFrame(0)
                wc.returnButton.performClick(nil)
                guard let sheet = wc.returnSheet else { t.fail("no Return… sheet"); wc.terminateCommand(nil); return }
                sheetSeen = wc.window?.attachedSheet === sheet.window
                sheet.field.stringValue = "40 + 1"
                sheet.okButton.performClick(nil)
            }
            ws.editor.string = "DbgCmd new total: 5"
            ev = printIt()
            t.check(sheetSeen, "Return… asks for the value in a sheet")
            t.check(ev?.error == nil && ws.editor.string == "DbgCmd new total: 5 42", "Return: part: answered 41, Print it shows 42", ws.editor.string)
            // Terminate: nothing is shown.
            s.onPause = { wc in wc.terminateButton.performClick(nil) }
            ws.editor.string = "DbgCmd new total: 5"
            let before = ws.output.plainText
            ev = printIt()
            t.check(ev?.terminated == true && ev?.error == nil && ws.editor.string == "DbgCmd new total: 5", "Terminate: Print it inserts nothing", ws.editor.string)
            t.check(ws.output.plainText == before, "Terminate: nothing reported", ws.output.plainText)
            // Over / Into / Out from a halt.
            var stops: [String] = []
            var script = ["over", "into", "out", "proceed"]
            s.onPause = { wc in
                stops.append("\(wc.pause.frames[0].name):\(highlighted(wc))")
                let next = script.isEmpty ? "proceed" : script.removeFirst()
                if next == "over" || next == "into" { t.check(wc.intoButton.isEnabled && wc.overButton.isEnabled && wc.outButton.isEnabled, "step buttons enabled for \(wc.pause.summary)") }
                switch next {
                case "over": wc.overButton.performClick(nil)
                case "into": wc.intoButton.performClick(nil)
                case "out": wc.outButton.performClick(nil)
                default: wc.proceedButton.performClick(nil)
                }
            }
            ws.editor.string = "DbgCmd new stepper"
            ev = printIt()
            t.check(stops == ["DbgCmd>>stepper:halt", "DbgCmd>>stepper:a := self two", "DbgCmd>>two:b := 2", "DbgCmd>>stepper:a := a + 1"],
                    "Over, Into, Out stop where expected", "\(stops)")
            t.check(ev?.error == nil && ws.editor.string == "DbgCmd new stepper 3", "Proceed after stepping finishes the evaluation", ws.editor.string)
        }
    }

    // MARK: 7.2-3 fix and continue (the Counter example)

    static func debuggerFixContinue(_ t: STSelfTest) {
        withDebugger(t) { s in
            guard let dir = copyExample("12_Counter") else { t.fail("could not copy Examples/12_Counter"); return }
            let file = (dir as NSString).appendingPathComponent("CounterController.st")
            let original = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            writeFile(file, original.replacingOccurrences(of: "step [ ^ 1 ]", with: "step [ ^ nil stepSize ]"))
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            guard let counter = STalk.shared.interpreter.globals["TheCounter"]?.value as? NSObject,
                  let button = try? STalk.shared.interpreter.send(counter, "button", []) as? NSButton,
                  let label = try? STalk.shared.interpreter.send(counter, "label", []) as? NSTextField else { t.fail("main.st did not open the counter"); return }
            var opened: ProjectWindowController?
            s.onPause = { wc in
                t.check(wc.pause.frames.map { $0.name }.prefix(2) == ["CounterController>>step", "CounterController>>increment:"], "paused in step, called by the button's action",
                        "\(wc.pause.frames.map { $0.name })")
                // Open in Editor, fix, Accept, back to the debugger, Restart.
                wc.selectFrame(0)
                wc.editorButton.performClick(nil)
                opened = STalk.shared.projectWindows.first { $0.project.root == pw.project.root }
                guard let ed = opened?.editor else { t.fail("no project editor"); wc.terminateCommand(nil); return }
                let sel = (ed.string as NSString).substring(with: ed.selectedRange())
                t.check(sel == "step [ ^ nil stepSize ]", "Open in Editor selects the method", sel)
                ed.insertText("step [ ^ 1 ]", replacementRange: ed.selectedRange())
                let err = opened?.accept()
                t.check(err == nil, "Accept while paused", err?.report ?? "")
                t.snapshot(wc.window, "debugger-fix")
                wc.window?.makeKeyAndOrderFront(nil)
                wc.restartButton.performClick(nil)
            }
            button.performClick(nil)
            t.check(label.stringValue == "1", "after Restart the label shows 1", label.stringValue)
            t.check(((try? String(contentsOfFile: file, encoding: .utf8)) ?? "").contains("step [ ^ 1 ]"), "the fix is saved in the file")
            button.performClick(nil)
            t.check(label.stringValue == "2", "the next click uses the fixed method", label.stringValue)
            // An error in an action: Proceed reports it as before; Terminate reports nothing.
            let ws = workspace(t, "")
            _ = try? STalk.shared.evaluate("CounterController extend [ step [ ^ nil stepAgain ] ]")
            s.onPause = { wc in wc.proceedButton.performClick(nil) }
            button.performClick(nil)
            t.check(ws.output.plainText.contains("nil does not understand #stepAgain"), "Proceed: the callback error goes to the Transcript", ws.output.plainText)
            let before = ws.output.plainText
            s.onPause = { wc in wc.terminateButton.performClick(nil) }
            button.performClick(nil)
            t.check(ws.output.plainText == before && label.stringValue == "2", "Terminate: nothing is reported, nothing changed")
            (try? STalk.shared.interpreter.send(counter, "window", []) as? NSWindow)?.close()
        }
    }

    // MARK: 7.2-4 evaluation pane and variable editing

    static func debuggerEval(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, "NSObject subclass: DbgEval [ | scale | calc: n [ | t | t := n + 1. scale := 2. self halt. ^ t * scale ] ]")
            s.onPause = { wc in
                wc.evalView.string = "t + n + scale"
                wc.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                wc.evalView.performPrintIt()
                t.check(wc.evalView.string == "t + n + scale 13", "Print it in the frame's context", wc.evalView.string)
                wc.evalView.string = "self zork"
                wc.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                // The error of an evaluation pauses again (nested); proceed it.
                s.onPause = { inner in inner.proceedButton.performClick(nil) }
                wc.evalView.performDoIt()
                t.check(wc.evalStatus.stringValue.contains("does not understand #zork"), "evaluation errors are shown in the pane", wc.evalStatus.stringValue)
                guard let row = wc.variableRows.firstIndex(where: { $0.name == "t" }), let field = wc.valueField(row: row) else {
                    t.fail("no value field for t"); wc.terminateCommand(nil); return
                }
                t.check(field.isEditable, "variable values are editable")
                field.stringValue = "t * 10"
                field.sendAction(field.action, to: field.target)
                t.check(wc.variableRows.first { $0.name == "t" }?.value == "60", "editing a value evaluates it in the frame and assigns it",
                        "\(wc.variableRows.map { "\($0.name)=\($0.value)" })")
                t.snapshot(wc.window, "debugger-eval")
                wc.proceedButton.performClick(nil)
            }
            let v = value("DbgEval new calc: 5")
            t.check(v == "120", "the assigned value is used when the method continues", v)
        }
    }

    // MARK: 7.2-5 nested pauses; closing a window terminates

    static func debuggerNested(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "#(1 2) collect: [:x | x / 0]")
            caret(ws, line: 1)
            var depthSeen = 0
            s.onPause = { first in
                s.onPause = { second in
                    depthSeen = s.windows.count
                    t.check(first.superseded && !first.supersededLabel.isHidden, "the older window says a newer one must be finished first")
                    t.check(!first.proceedButton.isEnabled && !first.restartButton.isEnabled && !first.terminateButton.isEnabled, "the older window's commands are disabled")
                    t.check(second.proceedButton.isEnabled, "the newer window's commands are enabled")
                    first.window?.performClose(nil)
                    t.check(first.window?.isVisible == true && first.command == nil, "the older window cannot be closed")
                    t.snapshot(first.window, "debugger-nested")
                    second.window?.performClose(nil)
                }
                first.evalView.string = "nil nestedZork"
                first.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                let r = first.evalView.performDoIt()
                t.check(r?.terminated == true, "closing the newer window terminated the nested evaluation")
                t.check(!first.superseded && first.proceedButton.isEnabled, "the older window is enabled again")
                first.window?.performClose(nil)
            }
            let before = ws.output.plainText
            let ev = ws.editor.performDoIt()
            t.check(depthSeen == 2, "a second debugger window opened for the nested pause")
            t.check(ev?.terminated == true && ws.output.plainText == before, "closing the window terminated the evaluation (nothing reported)")
            t.check(s.windows.isEmpty, "no debugger window left")
        }
    }

    // MARK: 4.6 tool displays do not pause

    static func debuggerSuppressed(_ t: STSelfTest) {
        withDebugger(t) { _ in
            define(t, """
            NSObject subclass: DbgBadDesc [ description [ ^ nil descZork ] ]
            STThrowingPropertyTestObject subclass: DbgBadProps [ label [ ^ nil labelZork ] ]
            NSObject subclass: DbgOwner [ | field | ]
            """)
            // Inspecting objects whose Smalltalk -description or property getter fails.
            if let o = try? STalk.shared.evaluate("DbgBadDesc new") as AnyObject? {
                let ic = STalk.shared.inspect(o)
                t.pump(0.1)
                t.check(ic.root.valueText.hasPrefix("a DbgBadDesc") || ic.root.valueText.hasPrefix("<DbgBadDesc"), "inspector shows the object", ic.root.valueText)
            }
            if let o = try? STalk.shared.evaluate("DbgBadProps new") as AnyObject? {
                let ic = STalk.shared.inspect(o)
                t.pump(0.1)
                if let g = ic.root.child(named: "Properties — STThrowingPropertyTestObject") {
                    let kids = ic.expand(g)
                    t.check(kids.first { $0.name == "label" }?.valueText == "nil" && kids.first { $0.name == "fine" }?.valueText == "42",
                            "a failing Smalltalk getter is read as nil", "\(kids.map { "\($0.name)=\($0.valueText)" })")
                } else { t.fail("no property group: \(ic.root.children.map { $0.name })") }
            }
            // A .stui outlet that cannot be set becomes a warning.
            let path = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-dbg-\(getpid()).stui")
            writeFile(path, """
            {"format": 1, "owner": "DbgOwner", "root": {"kind": "Window", "id": "window", "props": {"title": "Dbg", "frame": [100, 100, 200, 80]},
             "children": [{"kind": "Label", "id": "l", "outlet": "nope", "props": {"text": "x", "frame": [10, 10, 100, 24]}}]}}
            """)
            let warnings = value("(sys loadUI: '\(path)' owner: DbgOwner new) warnings")
            t.check(warnings.contains("outlet ''nope'' not set"), "the failed outlet is a load warning", warnings)
            try? FileManager.default.removeItem(atPath: path)
        }
    }

    // MARK: Accept / project load terminated in the debugger

    static func debuggerAcceptTerminate(_ t: STSelfTest) {
        withDebugger(t) { s in
            let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-dbg-accept-\(getpid())")
            try? FileManager.default.removeItem(atPath: dir)
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let file = (dir as NSString).appendingPathComponent("DbgAcc.st")
            writeFile(file, "NSObject subclass: DbgAcc [ Shared := 1. ]\n")
            var summaries: [String] = []
            s.onPause = { wc in summaries.append(wc.pause.summary); wc.terminateButton.performClick(nil) }
            let pw = STalk.shared.openProject(dir)
            t.pump(0.2)
            pw.open(file: file, select: nil)
            // The class variable initializer fails while the file is filed in again.
            pw.editor.string = "NSObject subclass: DbgAcc [ Shared := 1. Other := nil acceptZork. ]\n"
            let err = pw.accept()
            t.check(summaries.count == 1 && summaries[0].contains("acceptZork"), "Accept: the failing initializer pauses", "\(summaries)")
            t.check(err == nil, "a terminated Accept is not an error", err?.report ?? "")
            let out = pw.output.plainText
            t.check(!out.contains("accepted DbgAcc.st") && out.contains("the reload was stopped in the debugger") && !out.contains("Terminated"),
                    "the lower pane says the load was terminated, not accepted", out)
            pw.window?.close()
        }
    }

    // MARK: 7.2-7 when pausing is not possible

    static func debuggerCannotPause(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            // Inside a modal session.
            let modal = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 240, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            modal.isReleasedWhenClosed = false
            var failed = false
            let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
                MainActor.assumeIsolated {
                    failed = (try? STalk.shared.evaluate("1/0")) == nil
                    NSApp.stopModal()
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            NSApp.runModal(for: modal)
            modal.close()
            t.pump(0.1)
            t.check(failed, "the error is raised as without the debugger")
            t.check(s.refusals.last == "a modal window is open", "no pause inside a modal session", "\(s.refusals)")
            t.check(ws.output.plainText.contains("(debugger not opened: a modal window is open)"), "one line in the Transcript", ws.output.plainText)
            // While a view draws.
            define(t, "NSView subclass: DbgDrawView [ drawRect: r [ nil drawZork ] ]")
            let w = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 160, height: 100), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            if let v = (try? STalk.shared.evaluate("DbgDrawView new")) as? NSView {
                v.frame = NSRect(x: 0, y: 0, width: 160, height: 100)
                w.contentView = v
                w.orderFront(nil)
                v.display()
                t.pump(0.1)
                t.check(s.refusals.last == "a view is drawing", "no pause inside drawRect:", "\(s.refusals)")
                t.check(ws.output.plainText.contains("nil does not understand #drawZork"), "the drawing error is reported as before")
            } else { t.fail("could not make the view") }
            w.close()
        }
    }
}
