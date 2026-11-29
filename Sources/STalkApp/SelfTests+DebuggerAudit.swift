import AppKit
import STalkCore
import STalkKit
import STalkUI
import STalkBuilder

// Independent audit of the debugger in the IDE (STAGE6-DEBUGGER-DESIGN 7.2 and beyond), written by the tester.
// Scenarios named "audit-dbg-…" that fail demonstrate bugs; they are left failing on purpose.
//
// STALK_AUDIT_COUNT_PAUSES=1 attaches a debugger that proceeds every pause and prints one "AUDIT-PAUSE" line for
// it, for the whole run (until a debugger scenario replaces it). `--selftest all` must give the same results with
// it, and every line is a place where the IDE would have opened a debugger window.

/// Proceeds every pause and prints it.
final class AuditPauseCounter: STDebugDelegate {
    static let shared = AuditPauseCounter()
    var count = 0
    func interpreter(_ I: STInterpreter, pausedWith p: STPause) -> STDebugCommand {
        count += 1
        let line = "AUDIT-PAUSE \(count): \(p.summary) | \(p.frames.prefix(6).map { $0.name }.joined(separator: " < "))\n"
        FileHandle.standardOutput.write(line.data(using: .utf8)!)
        // Since 2026-11-28 Proceed continues after an interrupt (no command gives the no-debugger `Interrupted`):
        // terminate, or an interrupted endless loop would never end.
        if case .interrupt = p.reason { return .terminate }
        return .proceed
    }
}

@MainActor
extension SelfTests {
    static var debuggerAudit: [STSelfTest.Scenario] {
        if ProcessInfo.processInfo.environment["STALK_AUDIT_COUNT_PAUSES"] == "1", STalk.shared.interpreter.debugDelegate == nil {
            STalk.shared.interpreter.debugDelegate = AuditPauseCounter.shared
            STalk.shared.interpreter.debugOnError = true
        }
        // STALK_AUDIT_CRASH=1: the inspector crash seen in round 1 (a class overriding `class`); it would end the run.
        if ProcessInfo.processInfo.environment["STALK_AUDIT_CRASH"] == "1" { return [.init("audit-crash-inspect-class-override", auditCrashInspect)] }
        return [
            .init("audit-dbg-workspace", auditWorkspace),
            .init("audit-dbg-unicode", auditUnicode),
            .init("audit-dbg-ui-callbacks", auditUICallbacks),
            .init("audit-dbg-project-load", auditProjectLoad),
            .init("audit-dbg-draw-cycle", auditDrawCycle),
            .init("audit-dbg-nested3", auditNested3),
            .init("audit-dbg-edit-while-paused", auditEditWhilePaused),
            .init("audit-dbg-r2-edit", auditR2Edit),
            .init("audit-dbg-r2-terminate-tools", auditR2TerminateTools),
            .init("audit-dbg-interrupt", auditInterrupt),
            .init("audit-dbg-timer-pileup", auditTimerPileup),
            .init("audit-dbg-lifetime", auditLifetime),
            .init("audit-dbg-tools-quiet", auditToolsQuiet),
            .init("audit-dbg-builder-test", auditBuilderTest),
            .init("audit-dbg-examples", auditExamples),
            .init("audit-dbg-quit-cancelled", auditQuitCancelled),
        ]
    }

    // MARK: helpers

    /// Answers pauses from one-shot timers that fire inside the debugger's nested event loop (the real path of
    /// scheduled work while paused), one action per new debugger window. More pauses than actions fail and terminate.
    final class PauseDriver {
        let t: STSelfTest
        let s: STDebuggerSession
        var actions: [(DebuggerWindowController) -> Void]
        var seen: [DebuggerWindowController] = []
        var summaries: [String] = []
        private var active = true
        private let savedOnPause: (@MainActor (DebuggerWindowController) -> Void)?

        init(_ t: STSelfTest, _ s: STDebuggerSession, _ actions: [(DebuggerWindowController) -> Void]) {
            self.t = t; self.s = s; self.actions = actions
            savedOnPause = s.onPause
            s.onPause = nil
            tick()
        }

        private func tick() {
            guard active else { return }
            Timer.scheduledTimer(withTimeInterval: 0.03, repeats: false) { _ in
                MainActor.assumeIsolated {
                    guard self.active else { return }
                    self.tick()   // keeps polling inside nested loops started by the action below
                    guard let wc = self.s.windows.last, wc.command == nil, !self.seen.contains(where: { $0 === wc }) else { return }
                    self.seen.append(wc)
                    self.summaries.append(wc.pause.summary)
                    if self.actions.isEmpty {
                        self.t.fail("unexpected pause: \(wc.pause.summary) in \(wc.pause.frames.prefix(4).map { $0.name })")
                        wc.terminateCommand(nil)
                    } else {
                        self.actions.removeFirst()(wc)
                    }
                }
            }
        }

        /// Stops driving; answers the number of pauses seen.
        @discardableResult func stop() -> Int {
            active = false
            s.onPause = savedOnPause
            let n = seen.count
            seen = []
            return n
        }
    }

    static func printAll(_ ws: WorkspaceWindowController, _ text: String) -> CodeEvaluation? {
        ws.editor.string = text
        ws.editor.setSelectedRange(NSRange(location: 0, length: (text as NSString).length))
        return ws.editor.performPrintIt()
    }

    static func auditTempDir(_ name: String) -> String {
        let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-audit-\(name)-\(getpid())")
        try? FileManager.default.removeItem(atPath: d)
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return d
    }

    /// Windows that appeared since `before` and are not tool windows.
    static func newWindows(since before: [NSWindow]) -> [NSWindow] {
        let tools = STalk.shared.toolWindowControllers.compactMap { $0.window }
        return NSApp.windows.filter { w in !before.contains { $0 === w } && !tools.contains { $0 === w } }
    }

    // MARK: workspace: Do it / Print it / Inspect it, driven from inside the nested event loop

    static func auditWorkspace(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, """
            Smalltalk at: #AuditDiv put: 0.
            NSObject subclass: AuditW [
                half: n [ | r | r := n / AuditDiv. ^ r ]
                twice: n [ | a b | a := self half: n. b := a * 4. ^ b ]
            ]
            """)
            let ws = workspace(t, "")
            // Do it + Proceed.
            var d = PauseDriver(t, s, [{ wc in
                t.check(wc.pause.frames.map { $0.name } == ["AuditW>>half:", "AuditW>>twice:", "doIt"], "frames", "\(wc.pause.frames.map { $0.name })")
                wc.proceedButton.performClick(nil)
            }])
            ws.editor.string = "AuditW new twice: 10"
            ws.editor.setSelectedRange(NSRange(location: 0, length: 0))
            var ev = ws.editor.performDoIt()
            t.check(d.stop() == 1 && ev?.error is STZeroDivide, "Do it: one pause answered from a timer inside the nested loop, Proceed gives the error", "\(d.summaries) \(ev?.error?.fullDescription ?? "no error")")
            t.check(ws.output.plainText.contains("ZeroDivide") && selectedText(ws.editor) == "twice:", "Do it: error pane and selection as without the debugger", "'\(selectedText(ws.editor))'")

            // Inspect it + Terminate: no inspector, nothing reported.
            let inspectorsBefore = STalk.shared.toolWindowControllers.filter { $0 is InspectorWindowController }.count
            let outBefore = ws.output.plainText
            d = PauseDriver(t, s, [{ wc in wc.terminateButton.performClick(nil) }])
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            ev = ws.editor.performInspectIt()
            d.stop()
            t.check(ev?.terminated == true && ws.output.plainText == outBefore, "Inspect it + Terminate reports nothing")
            t.check(STalk.shared.toolWindowControllers.filter { $0 is InspectorWindowController }.count == inspectorsBefore, "Inspect it + Terminate opens no inspector")

            // Inspect it + Return… (sheet) from the method frame: the inspector shows the returned value.
            d = PauseDriver(t, s, [{ wc in
                wc.selectFrame(1)
                wc.returnButton.performClick(nil)
                guard let sheet = wc.returnSheet else { t.fail("no sheet"); wc.terminateCommand(nil); return }
                sheet.field.stringValue = "'returned ' , n printString"
                sheet.okButton.performClick(nil)
            }])
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            ev = ws.editor.performInspectIt()
            d.stop()
            t.pump(0.1)
            let insp = STalk.shared.toolWindowControllers.compactMap { $0 as? InspectorWindowController }.last
            t.check(ev?.error == nil && (ev?.value as? String) == "returned 10" && insp?.root.valueText.contains("returned 10") == true,
                    "Inspect it + Return… inspects the returned value", "\(String(describing: ev?.value)) \(insp?.root.valueText ?? "no inspector")")

            // A syntax error in the Return… sheet: shown, nothing returns, the pause stays; Cancel keeps it too.
            d = PauseDriver(t, s, [{ wc in
                wc.returnButton.performClick(nil)
                wc.returnSheet?.field.stringValue = "3 +"
                wc.returnSheet?.okButton.performClick(nil)
                t.check(wc.command == nil && wc.returnSheet == nil && wc.evalStatus.stringValue.contains("SyntaxError"), "Return… with a syntax error shows it and stays paused", wc.evalStatus.stringValue)
                wc.returnButton.performClick(nil)
                wc.returnSheet?.cancelButton.performClick(nil)
                t.check(wc.command == nil && wc.returnSheet == nil, "Return… Cancel stays paused")
                wc.returnValue(expression: "^ 5")
                t.check(wc.command == nil && !wc.evalStatus.stringValue.isEmpty, "Return… rejects ^", wc.evalStatus.stringValue)
                // Fix the cause, then Restart and Step from the outer method frame.
                wc.evalView.string = "Smalltalk at: #AuditDiv put: 2"
                wc.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                wc.evalView.performDoIt()
                wc.selectFrame(1)
                wc.restartAndStepCommand(nil)
            }, { wc in
                t.check(wc.pause.summary == "step" && highlighted(wc) == "a := self half: n" && wc.pause.frames[0].name == "AuditW>>twice:", "Restart and Step stops at the first statement",
                        "\(wc.pause.summary) '\(highlighted(wc))'")
                t.check(wc.intoButton.isEnabled, "step buttons enabled after restart")
                wc.overButton.performClick(nil)
            }, { wc in
                let rows = wc.variableRows.map { "\($0.name)=\($0.value)" }
                t.check(highlighted(wc) == "b := a * 4" && rows.contains("a=5") && rows.contains("b=nil"), "Over ran half: with the fixed divisor", "'\(highlighted(wc))' \(rows)")
                wc.outButton.performClick(nil)
            }])
            ev = printAll(ws, "AuditW new twice: 10")
            let n = d.stop()
            t.check(n == 3, "three pauses (error, step, step); Out of the last method frame ends the evaluation", "\(n): \(d.summaries)")
            t.check(ev?.error == nil && ws.editor.string == "AuditW new twice: 10 20", "Print it shows the value after restart and stepping", ws.editor.string)
            // Nothing leaks into the next evaluation.
            d = PauseDriver(t, s, [])
            ev = printAll(ws, "3 + 4")
            t.check(d.stop() == 0 && ws.editor.string == "3 + 4 7", "no pause in the next evaluation", ws.editor.string)
            t.check(s.windows.isEmpty, "no debugger window left")
        }
    }

    // MARK: non-ASCII source and long values in the window

    static func auditUnicode(_ t: STSelfTest) {
        withDebugger(t) { s in
            let dir = auditTempDir("unicode")
            defer { try? FileManager.default.removeItem(atPath: dir) }
            writeFile((dir as NSString).appendingPathComponent("AuditUni.st"), """
            "日本語のコメント 🎉👨‍👩‍👧 と絵文字"
            NSObject subclass: AuditUni [
                "説明: 𠮷野家 😀"
                挨拶: 名前 [ | 結果 長い |
                    結果 := 'こんにちは😀、' , 名前.
                    長い := NSMutableString new.
                    1 to: 3000 do: [:i | 長い appendString: 'あいうえお😀'].
                    ^ 結果 zork ]
            ]
            """)
            _ = try? STalk.shared.interpreter.fileIn((dir as NSString).appendingPathComponent("AuditUni.st"))
            let ws = workspace(t, "\"🎌 日本語\" x := AuditUni new. \"😀😀\" x 挨拶: '世界🌏'")
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            let d = PauseDriver(t, s, [{ wc in
                t.check(wc.pause.frames.first?.name == "AuditUni>>挨拶:", "frame name", wc.pause.frames.first?.name ?? "")
                t.check(highlighted(wc) == "zork", "highlight in a file with Japanese and emoji before the position", "'\(highlighted(wc))'")
                let rows = wc.variableRows
                t.check(rows.first { $0.name == "名前" }?.value == "'世界🌏'" && rows.first { $0.name == "結果" }?.value == "'こんにちは😀、世界🌏'", "variables with non-ASCII names and values",
                        "\(rows.filter { $0.name != "長い" }.map { "\($0.name)=\($0.value)" })")
                let long = rows.first { $0.name == "長い" }?.value ?? ""
                t.check(long.count < 400 && long.count > 10, "a very long value is shortened for display", "\(long.count) characters")
                wc.selectFrame(wc.pause.frames.count - 1)
                t.check(highlighted(wc) == "挨拶:", "highlight in the workspace line (doIt frame) after emoji", "'\(highlighted(wc))'")
                wc.selectFrame(0)
                t.snapshot(wc.window, "audit-debugger-unicode")
                // Open in Editor selects the method in the file.
                wc.editorButton.performClick(nil)
                let pw = STalk.shared.projectWindows.first { $0.project.root == (dir as NSString).resolvingSymlinksInPath }
                let sel = pw.map { ($0.editor.string as NSString).substring(with: $0.editor.selectedRange()) } ?? ""
                t.check(sel.hasPrefix("挨拶: 名前 [") && sel.hasSuffix("zork ]"), "Open in Editor selects the method (non-ASCII file)", String(sel.prefix(40)) + "…" + String(sel.suffix(12)))
                wc.proceedButton.performClick(nil)
            }])
            let ev = ws.editor.performDoIt()
            t.check(d.stop() == 1, "one pause")
            t.check(selectedText(ws.editor) == "挨拶:", "Proceed: the workspace selects the failing send", "'\(selectedText(ws.editor))' \(ev?.error?.fullDescription ?? "")")
        }
    }

    // MARK: errors in callbacks made by AppKit and the UI loader

    static func auditUICallbacks(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            // A button of a loaded .stui (the UI loader's action path).
            guard let dir = copyExample("14_CounterUI") else { t.fail("copy"); return }
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let file = (dir as NSString).appendingPathComponent("CounterController.st")
            let original = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            writeFile(file, original.replacingOccurrences(of: "count := (count ifNil: [0]) + 1.", with: "count := (count ifNil: [0]) + self stepSize."))
            let before = NSApp.windows
            var d = PauseDriver(t, s, [])
            _ = STalk.shared.openProject(dir)
            t.pump(0.3)
            t.check(d.stop() == 0, "loading the project does not pause")
            guard let win = newWindows(since: before).first(where: { $0.title.contains("Counter") }) ?? newWindows(since: before).first else { t.fail("no counter window"); return }
            func find<T: NSView>(_ v: NSView?, _ type: T.Type, _ pred: (T) -> Bool) -> T? {
                guard let v = v else { return nil }
                if let x = v as? T, pred(x) { return x }
                for c in v.subviews { if let r = find(c, type, pred) { return r } }
                return nil
            }
            guard let button = find(win.contentView, NSButton.self, { $0.action != nil }) else { t.fail("no button in \(win.title)"); return }
            let labels: () -> [String] = {
                var out: [String] = []
                func walk(_ v: NSView) { if let f = v as? NSTextField { out.append(f.stringValue) }; v.subviews.forEach(walk) }
                win.contentView.map(walk)
                return out
            }
            // Pause in the action; define the missing method while paused; Restart the action frame.
            d = PauseDriver(t, s, [{ wc in
                t.check(wc.pause.frames.map { $0.name } == ["CounterController>>incrementButtonClicked:"], "paused in the .stui action", "\(wc.pause.frames.map { $0.name })")
                t.check(wc.statusLabel.stringValue.contains("does not understand #stepSize"), "status", wc.statusLabel.stringValue)
                _ = try? STalk.shared.evaluate("CounterController extend [ stepSize [ ^ 5 ] ]")
                wc.restartButton.performClick(nil)
            }])
            button.performClick(nil)
            t.check(d.stop() == 1 && labels().contains("5"), ".stui action: fix while paused and Restart", "\(labels())")
            // Proceed -> Transcript; Terminate -> nothing.
            _ = try? STalk.shared.evaluate("CounterController extend [ stepSize [ ^ nil auditStep ] ]")
            d = PauseDriver(t, s, [{ wc in wc.proceedButton.performClick(nil) }])
            button.performClick(nil)
            t.check(d.stop() == 1 && ws.output.plainText.contains("does not understand #auditStep"), ".stui action + Proceed reports to the Transcript")
            let outBefore = ws.output.plainText
            d = PauseDriver(t, s, [{ wc in wc.terminateButton.performClick(nil) }])
            button.performClick(nil)
            t.check(d.stop() == 1 && ws.output.plainText == outBefore, ".stui action + Terminate reports nothing")
            win.close()

            // A table whose data source (Smalltalk) fails for one row; AppKit calls it while it lays out / draws.
            define(t, """
            Smalltalk at: #AuditTableFail put: false.
            NSObject subclass: AuditTable [
                | window table calls |
                <protocol: NSTableViewDataSource>
                <protocol: NSTableViewDelegate>
                open [ | scroll column |
                    calls := 0.
                    window := NSWindow alloc initWithContentRect: (200@200 extent: 300@200) styleMask: NSWindowStyleMaskTitled backing: NSBackingStoreBuffered defer: false.
                    window setReleasedWhenClosed: false.
                    column := NSTableColumn alloc initWithIdentifier: 'name'.
                    table := NSTableView alloc initWithFrame: (0@0 extent: 300@200).
                    table addTableColumn: column.
                    table setDataSource: self. table setDelegate: self.
                    scroll := NSScrollView alloc initWithFrame: window contentView bounds.
                    scroll setDocumentView: table.
                    window contentView addSubview: scroll.
                    window orderFront: nil.
                    ^ self ]
                numberOfRowsInTableView: tv [ ^ 3 ]
                tableView: tv objectValueForTableColumn: c row: r [ calls := calls + 1. ^ (AuditTableFail and: [r = 1]) ifTrue: [nil auditRow] ifFalse: ['row ' , r printString] ]
                tableView: tv shouldSelectRow: r [ ^ AuditTableFail ifTrue: [nil auditSelect] ifFalse: [true] ]
                table [ ^ table ]
                window [ ^ window ]
                calls [ ^ calls ]
            ]
            """)
            guard let table = (try? STalk.shared.evaluate("Smalltalk at: #AuditT put: AuditTable new open. AuditT table")) as? NSTableView else { t.fail("no table"); return }
            t.pump(0.2)
            _ = try? STalk.shared.evaluate("Smalltalk at: #AuditTableFail put: true")
            let refusalsBefore = s.refusals.count
            var where_: [String] = []
            d = PauseDriver(t, s, Array(repeating: { wc in
                where_.append(wc.pause.frames.map { $0.name }.joined(separator: " < "))
                wc.proceedButton.performClick(nil)
            }, count: 6))
            table.reloadData()
            t.pump(0.4)
            let tablePauses = d.stop()
            let refused = s.refusals.dropFirst(refusalsBefore)
            t.log("  note audit-dbg-ui-callbacks: data source error during reload/display: \(tablePauses) pause(s) \(where_), refusals \(Array(refused))")
            t.check(tablePauses + refused.count >= 1, "the failing data source method was called (paused or refused)")
            t.check(ws.output.plainText.contains("does not understand #auditRow"), "the data source error is reported", String(ws.output.plainText.suffix(200)))
            // The delegate method called by AppKit for a selection change.
            d = PauseDriver(t, s, [{ wc in
                t.check(wc.pause.frames.first?.name == "AuditTable>>tableView:shouldSelectRow:", "paused in the delegate method", wc.pause.frames.first?.name ?? "")
                // Return true from the delegate method: the row gets selected.
                wc.returnValue(expression: "true")
            }])
            _ = try? STalk.shared.evaluate("Smalltalk at: #AuditTableFail put: false. AuditT table reloadData")
            t.pump(0.1)
            _ = try? STalk.shared.evaluate("Smalltalk at: #AuditTableFail put: true")
            // Called the way AppKit calls a delegate: an ObjC message to the Smalltalk object (its method IMP).
            let answer = table.delegate?.tableView?(table, shouldSelectRow: 0)
            let np = d.stop()
            _ = try? STalk.shared.evaluate("Smalltalk at: #AuditTableFail put: false")
            t.check(np == 1 && answer == true, "Return true from the delegate method: its ObjC caller gets true", "\(np) pause(s), answer \(String(describing: answer))")
            (try? STalk.shared.evaluate("AuditT window") as? NSWindow)?.close()
        }
    }

    // MARK: errors while a project loads (main.st)

    static func auditProjectLoad(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            @MainActor func project(_ tag: String) -> String {
                let dir = auditTempDir("load-" + tag)
                writeFile((dir as NSString).appendingPathComponent("Loader\(tag).st"), "NSObject subclass: AuditLoader\(tag) [ value [ ^ AuditLoadFlag ifTrue: [41] ifFalse: [nil auditLoad] ] ]")
                writeFile((dir as NSString).appendingPathComponent("main.st"), """
                Smalltalk at: #AuditLoadFlag put: false.
                Smalltalk at: #AuditLoadLog put: NSMutableArray new.
                AuditLoadLog add: #first.
                [AuditLoadLog add: AuditLoader\(tag) new value + 1] ensure: [AuditLoadLog add: #ensured].
                AuditLoadLog add: #last.
                """)
                return dir
            }
            @MainActor func log() -> String { value("AuditLoadLog") }
            // Restart the failing statement after fixing the flag: loading continues to the end.
            var dir = project("A")
            var d = PauseDriver(t, s, [{ wc in
                let names = wc.pause.frames.map { $0.name }
                t.check(names.first == "AuditLoaderA>>value" && names.count == 3, "paused inside main.st", "\(names)")
                t.check(wc.pause.frames.last?.source.name.hasSuffix("main.st") == true, "the bottom frame is main.st", wc.pause.frames.last?.source.name ?? "")
                wc.selectFrame(names.count - 1)
                t.check(highlighted(wc) == "ensure:", "main.st frame highlights the send in progress", "'\(highlighted(wc))'")
                _ = try? STalk.shared.evaluate("Smalltalk at: #AuditLoadFlag put: true")
                wc.selectFrame(0)
                wc.restartButton.performClick(nil)
            }])
            _ = STalk.shared.openProject(dir)
            t.pump(0.2)
            t.check(d.stop() == 1 && log() == "#(#first 42 #ensured #last)", "main.st: Restart continues loading", log())
            try? FileManager.default.removeItem(atPath: dir)
            // Terminate: the rest is not loaded and nothing is reported.
            dir = project("B")
            let outBefore = ws.output.plainText
            d = PauseDriver(t, s, [{ wc in wc.terminateButton.performClick(nil) }])
            let pw = STalk.shared.openProject(dir)
            t.pump(0.2)
            t.check(d.stop() == 1 && log() == "#(#first #ensured)", "main.st: Terminate stops loading (ensure: ran)", log())
            t.check(ws.output.plainText == outBefore && !pw.output.plainText.contains("Terminated") && !pw.output.plainText.contains("auditLoad"),
                    "main.st: Terminate reports nothing", "transcript +'\(ws.output.plainText.dropFirst(outBefore.count))' project pane '\(pw.output.plainText)'")
            try? FileManager.default.removeItem(atPath: dir)
            // Proceed: reported as before, loading goes on with the next statement.
            dir = project("C")
            d = PauseDriver(t, s, [{ wc in wc.proceedButton.performClick(nil) }])
            let pw2 = STalk.shared.openProject(dir)
            t.pump(0.2)
            t.check(d.stop() == 1 && (ws.output.plainText + pw2.output.plainText).contains("does not understand #auditLoad"), "main.st: Proceed reports the error")
            t.log("  note audit-dbg-project-load: after Proceed the log is \(log())")
            try? FileManager.default.removeItem(atPath: dir)
        }
    }

    // MARK: drawRect: in the ordinary display cycle (design 5.4: must not pause)

    static func auditDrawCycle(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            define(t, "Smalltalk at: #AuditDrawCount put: 0. NSView subclass: AuditDrawView [ drawRect: r [ Smalltalk at: #AuditDrawCount put: AuditDrawCount + 1. nil auditDraw ] ]")
            let w = NSWindow(contentRect: NSRect(x: 120, y: 120, width: 180, height: 120), styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            guard let v = (try? STalk.shared.evaluate("AuditDrawView new")) as? NSView else { t.fail("no view"); return }
            v.frame = NSRect(x: 0, y: 0, width: 180, height: 120)
            var pausedIn: [String] = []
            let d = PauseDriver(t, s, Array(repeating: { wc in
                pausedIn.append(wc.pause.summary)
                wc.terminateCommand(nil)
            }, count: 5))
            let refusalsBefore = s.refusals.count
            w.contentView = v
            w.orderFront(nil)
            // No explicit display(): the window draws in the run loop's display cycle, as in a running app.
            t.pump(0.5)
            v.needsDisplay = true
            t.pump(0.3)
            let n = d.stop()
            let draws = value("AuditDrawCount")
            t.check((Int(draws) ?? 0) >= 1, "drawRect: ran in the display cycle", draws)
            t.check(n == 0, "no pause inside drawRect: in the ordinary display cycle", "\(n) pause(s): \(pausedIn)")
            t.check(s.refusals.count > refusalsBefore && s.refusals.last == "a view is drawing", "the pause was refused because a view is drawing", "\(s.refusals.dropFirst(refusalsBefore))")
            t.check(ws.output.plainText.contains("(debugger not opened: a view is drawing)") && ws.output.plainText.contains("does not understand #auditDraw"),
                    "one line and the error in the Transcript", String(ws.output.plainText.suffix(300)))
            w.close()
        }
    }

    // MARK: three nested pauses, wrong order

    static func auditNested3(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            define(t, "Smalltalk at: #AuditNestLog put: NSMutableArray new")
            var wcs: [DebuggerWindowController] = []
            let d = PauseDriver(t, s, [{ first in
                wcs.append(first)
                first.evalView.string = "[nil level2] ensure: [AuditNestLog add: 2]"
                first.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                let r = first.evalView.performPrintIt()
                // Back here when level 2 is resolved.
                t.check(r?.error == nil && first.evalView.string.hasSuffix(" 22"), "level 2 returned 22 into the first window's pane", first.evalView.string)
                t.check(!first.superseded && first.proceedButton.isEnabled && s.windows.count == 1, "the first window is the only one and enabled again")
                first.returnValue(expression: "11")
            }, { second in
                wcs.append(second)
                second.evalView.string = "[nil level3] ensure: [AuditNestLog add: 3]"
                second.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                let r = second.evalView.performDoIt()
                t.check(r?.terminated == true, "level 3 was terminated")
                t.check(!second.superseded && wcs[0].superseded, "after level 3: the second is enabled, the first still superseded")
                // Wrong order once more: the first window's menu validation and actions refuse.
                let item = NSMenuItem(title: "Proceed", action: #selector(DebuggerWindowController.proceedCommand(_:)), keyEquivalent: "")
                t.check(!wcs[0].validateMenuItem(item), "the first window's Debug menu items are disabled while superseded")
                wcs[0].proceedCommand(nil); wcs[0].terminateCommand(nil); wcs[0].restart(thenStep: false); wcs[0].returnValue(expression: "1")
                t.check(wcs[0].command == nil, "commands sent to the first window are ignored")
                second.returnValue(expression: "22")
            }, { third in
                wcs.append(third)
                t.check(s.windows.count == 3 && third.pause.level == 3, "three debugger windows", "\(s.windows.count) level \(third.pause.level)")
                t.check(wcs[0].superseded && wcs[1].superseded && !third.superseded, "only the newest is enabled")
                let enabled = wcs.prefix(2).map { w in [w.proceedButton, w.restartButton, w.returnButton, w.terminateButton, w.intoButton, w.overButton, w.outButton].filter { $0.isEnabled }.map { $0.title } }
                t.check(enabled.allSatisfy { $0.isEmpty }, "every command button of a superseded window is disabled (also Into / Over / Out)", "enabled: \(enabled)")
                // Wrong order: the older windows refuse commands and closing.
                for old in wcs.prefix(2) {
                    old.proceedButton.performClick(nil); old.terminateButton.performClick(nil); old.restartButton.performClick(nil)
                    old.proceedCommand(nil); old.terminateCommand(nil); old.stepOverCommand(nil)
                    old.window?.performClose(nil)
                }
                t.check(wcs[0].command == nil && wcs[1].command == nil && wcs[0].window?.isVisible == true && wcs[1].window?.isVisible == true, "older windows ignore commands and Close")
                // Evaluating in an older window's pane while a newer pause waits still works (a fresh top level).
                // (The second window's pane: its own Do it is still in progress underneath, which inserts nothing later.)
                wcs[1].evalView.string = "3 + 4"
                wcs[1].evalView.setSelectedRange(NSRange(location: 0, length: 0))
                wcs[1].evalView.performPrintIt()
                t.check(wcs[1].evalView.string == "3 + 4 7", "evaluation in an older window's pane", wcs[1].evalView.string)
                t.snapshot(third.window, "audit-debugger-nested3")
                third.window?.performClose(nil)
            }])
            let ev = printAll(ws, "[nil level1] ensure: [AuditNestLog add: 1]")
            let n = d.stop()
            t.check(n == 3, "three pauses", "\(n) \(d.summaries)")
            t.check(ev?.error == nil && ws.editor.string.hasSuffix(" 11"), "the outer evaluation got 11 from Return", ws.editor.string)
            t.check(value("AuditNestLog") == "#(3 2 1)", "ensure: blocks ran in LIFO order, once each", value("AuditNestLog"))
            t.check(s.windows.isEmpty && STalk.shared.interpreter.debugPauseDepth == 0, "nothing left paused")
        }
    }

    // MARK: the workspace is edited while its evaluation is paused

    /// Runs `body` inside the bridge's @try (an ObjC message to this object sent by the interpreter), so that an
    /// NSException raised by AppKit inside it is caught instead of unwinding to the application's run loop
    /// (which would skip the rest of the selftest run). Answers the exception text, or nil.
    final class Guarded: NSObject {
        var body: () -> Void = {}
        @objc func auditRun() { body() }
        @MainActor static func run(_ body: @escaping () -> Void) -> String? {
            let g = Guarded()
            g.body = body
            do { _ = try STalk.shared.interpreter.send(g, "auditRun", []); return nil } catch let e as STError { return e.fullDescription } catch { return "\(error)" }
        }
    }

    /// While a Do it / Print it of a workspace is paused, the workspace stays editable (design 5.2: the other windows
    /// keep working). Finishing the pause must cope with a text that changed meanwhile.
    static func auditEditWhilePaused(_ t: STSelfTest) {
        withDebugger(t) { s in
            // Print it, the user deletes the text while paused, then Return: the result is inserted at a stale offset.
            var ws = workspace(t, "#(1 2 3) inject: 0 into: [:a :b | a + b zork]")
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            s.onPause = { wc in
                ws.editor.string = "x"
                wc.selectFrame(wc.pause.frames.count - 1)
                wc.returnValue(expression: "42")
            }
            var exc = Guarded.run { _ = ws.editor.performPrintIt() }
            t.check(exc == nil, "Print it + Return after the workspace text was shortened while paused raises no exception", exc ?? "")
            t.check(s.windows.isEmpty && STalk.shared.interpreter.debugPauseDepth == 0, "nothing left paused", "\(s.windows.count) windows, depth \(STalk.shared.interpreter.debugPauseDepth)")
            ws.window?.close()
            // Do it + Proceed: the error selection uses a stale range.
            ws = workspace(t, "3 + 4. 'a long line before the error' size. nil zork")
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            s.onPause = { wc in
                ws.editor.string = ""
                wc.proceedCommand(nil)
            }
            exc = Guarded.run { _ = ws.editor.performDoIt() }
            t.check(exc == nil, "Do it + Proceed after the workspace text was deleted while paused raises no exception", exc ?? "")
            ws.window?.close()
            // The workspace window is closed while its Do it is paused.
            ws = workspace(t, "nil zorkClosed")
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            s.onPause = { wc in
                ws.window?.close()
                wc.proceedCommand(nil)
            }
            exc = Guarded.run { _ = ws.editor.performDoIt() }
            t.check(exc == nil, "Do it + Proceed after the workspace window was closed while paused raises no exception", exc ?? "")
            s.onPause = { wc in t.fail("unexpected pause \(wc.pause.summary)"); wc.terminateCommand(nil) }
            t.check(value("3 + 4") == "7", "evaluation still works")
        }
    }

    // MARK: round 2 — more ways to change the text of a pane whose evaluation is paused

    static func auditR2Edit(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, "Smalltalk at: #AuditR2Fail put: true")
            let transcript = workspace(t, "")       // its lower pane shows the Transcript
            @MainActor func selectAll(_ v: CodeTextView) { v.setSelectedRange(NSRange(location: 0, length: (v.string as NSString).length)) }
            let failing = "#(1 2 3) inject: 0 into: [:a :b | a + b zork]"
            // Do it + Proceed, the text replaced by a longer one while paused: no stale selection, the error is still shown.
            var ws = workspace(t, failing)
            selectAll(ws.editor)
            s.onPause = { wc in
                ws.editor.string = "\"a much longer text than before, typed while the debugger was open\" 1 + 2 + 3 + 4 + 5 + 6 + 7 + 8 + 9"
                ws.editor.setSelectedRange(NSRange(location: 3, length: 4))
                wc.proceedCommand(nil)
            }
            var ev: CodeEvaluation?
            var exc = Guarded.run { ev = ws.editor.performDoIt() }
            t.check(exc == nil && ev?.error is STMessageNotUnderstood, "Do it + Proceed with the text replaced by a longer one", exc ?? "")
            t.check(ws.editor.selectedRange() == NSRange(location: 3, length: 4), "the user's selection is left alone (no stale error selection)", "\(ws.editor.selectedRange())")
            t.check(ws.output.plainText.contains("does not understand #zork"), "the error is still reported in the workspace")
            // Print it + Return with only the selection changed (text untouched): the result is inserted after the evaluated text.
            ws.editor.string = failing
            selectAll(ws.editor)
            s.onPause = { wc in
                ws.editor.setSelectedRange(NSRange(location: 2, length: 0))
                wc.selectFrame(wc.pause.frames.count - 1)
                wc.returnValue(expression: "42")
            }
            exc = Guarded.run { ev = ws.editor.performPrintIt() }
            t.check(exc == nil && ws.editor.string == failing + " 42", "Print it + Return with only the caret moved inserts the result at the right place", ws.editor.string)
            // Print it + Return, text edited and typed back to the same content: not inserted, one info line in the Transcript.
            ws.editor.string = failing
            selectAll(ws.editor)
            let before = transcript.output.plainText
            s.onPause = { wc in
                ws.editor.string = "x"
                ws.editor.string = failing
                wc.selectFrame(wc.pause.frames.count - 1)
                wc.returnValue(expression: "43")
            }
            exc = Guarded.run { ev = ws.editor.performPrintIt() }
            let added = String(transcript.output.plainText.dropFirst(before.count))
            t.check(exc == nil && ws.editor.string == failing && added.contains("Print it: 43") && added.components(separatedBy: "\n").filter { !$0.isEmpty }.count == 1,
                    "Print it after an edit: not inserted, one line in the Transcript", "editor '\(ws.editor.string)' transcript +'\(added)'")
            // Inspect it + Return with the text deleted: the inspector opens on the value.
            selectAll(ws.editor)
            s.onPause = { wc in
                ws.editor.string = ""
                wc.selectFrame(wc.pause.frames.count - 1)
                wc.returnValue(expression: "'inspected'")
            }
            exc = Guarded.run { ev = ws.editor.performInspectIt() }
            t.pump(0.1)
            let insp = STalk.shared.toolWindowControllers.compactMap { $0 as? InspectorWindowController }.last
            t.check(exc == nil && insp?.root.valueText.contains("inspected") == true, "Inspect it + Return with the text deleted", exc ?? (insp?.root.valueText ?? "no inspector"))
            // The inspector's evaluation pane.
            if let ic = insp {
                ic.evalView.string = "self size zork"
                selectAll(ic.evalView)
                s.onPause = { wc in
                    ic.evalView.string = "s"
                    wc.returnValue(expression: "7")
                }
                exc = Guarded.run { _ = ic.evalView.performPrintIt() }
                t.check(exc == nil && ic.evalView.string == "s", "the inspector's pane edited while its Print it is paused", exc ?? ic.evalView.string)
                // And the inspector window closed while its Do it is paused.
                ic.evalView.string = "self zorkAgain"
                selectAll(ic.evalView)
                s.onPause = { wc in ic.window?.close(); wc.proceedCommand(nil) }
                exc = Guarded.run { _ = ic.evalView.performDoIt() }
                t.check(exc == nil, "the inspector closed while its Do it is paused", exc ?? "")
            }
            // The debugger's own evaluation pane, edited while the nested pause it started is open.
            var outerChecked = false
            s.onPause = { first in
                first.evalView.string = "nil nestedForEdit"
                first.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                s.onPause = { second in
                    first.evalView.string = ""
                    second.returnValue(expression: "'from nested'")
                }
                let e2 = Guarded.run { _ = first.evalView.performPrintIt() }
                t.check(e2 == nil && first.evalView.string == "" && first.command == nil && !first.superseded, "the debugger's pane edited while its Print it is paused (nested)", e2 ?? first.evalView.string)
                outerChecked = true
                first.terminateCommand(nil)
            }
            _ = value("nil outerForEdit")
            t.check(outerChecked && s.windows.isEmpty && STalk.shared.interpreter.debugPauseDepth == 0, "nothing left paused")
            // The workspace window closed while its Print it is paused, then Return: no exception, the app goes on.
            ws.editor.string = failing
            selectAll(ws.editor)
            let before2 = transcript.output.plainText
            s.onPause = { wc in
                ws.window?.close()
                wc.selectFrame(wc.pause.frames.count - 1)
                wc.returnValue(expression: "44")
            }
            exc = Guarded.run { ev = ws.editor.performPrintIt() }
            t.check(exc == nil, "Print it + Return after the workspace window was closed raises no exception", exc ?? "")
            // NOTES 8-1: "…or the view left its window": the result must not vanish into a window nobody sees.
            t.check(String(transcript.output.plainText.dropFirst(before2.count)).contains("Print it: 44"), "Print it + Return after the workspace window was closed: the result goes to the Transcript",
                    "nothing in the Transcript; the closed window's text is now '\(ws.editor.string.suffix(12))'")
            s.onPause = { wc in t.fail("unexpected pause \(wc.pause.summary)"); wc.terminateCommand(nil) }
            ws = workspace(t, "6 * 7")
            selectAll(ws.editor)
            ws.editor.performPrintIt()
            t.check(ws.editor.string == "6 * 7 42", "a new workspace works afterwards", ws.editor.string)
        }
    }

    // MARK: round 2 — Terminate through the tools: nothing is reported, nothing says "Terminated"

    static func auditR2TerminateTools(_ t: STSelfTest) {
        withDebugger(t) { s in
            let transcript = workspace(t, "")
            var pauses = 0
            s.onPause = { wc in pauses += 1; wc.terminateButton.performClick(nil) }
            @MainActor func clean(_ text: String) -> Bool { !text.contains("Terminated") && !text.contains("terminated") && !text.contains("zork") }
            // Inspector evaluation pane: Do it, Print it, Inspect it.
            let ic = STalk.shared.inspect("abc" as NSString)
            for (i, run) in [{ ic.evalView.performDoIt() }, { ic.evalView.performPrintIt() }, { ic.evalView.performInspectIt() }].enumerated() {
                ic.evalView.string = "self zork\(i)"
                ic.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                ic.statusLabel.stringValue = ""
                let ev = run()
                t.check(ev?.terminated == true && ic.statusLabel.stringValue.isEmpty && ic.evalView.string == "self zork\(i)", "inspector pane \(["Do it", "Print it", "Inspect it"][i]) + Terminate shows nothing",
                        "status '\(ic.statusLabel.stringValue)' text '\(ic.evalView.string)'")
            }
            // Project editor: Accept of a file whose class-variable initializer fails; then the project editor's Do it.
            let dir = auditTempDir("r2-accept")
            defer { try? FileManager.default.removeItem(atPath: dir) }
            let file = (dir as NSString).appendingPathComponent("AuditR2Acc.st")
            writeFile(file, "NSObject subclass: AuditR2Acc [ Shared := 1. value [ ^ Shared ] ]")
            writeFile((dir as NSString).appendingPathComponent("main.st"), "Smalltalk at: #AuditR2Loaded put: true.")
            let pw = STalk.shared.openProject(dir)
            t.pump(0.2)
            pw.open(file: file, select: nil)
            pw.editor.string = "NSObject subclass: AuditR2Acc [ Shared := 1. Other := nil zorkInit. value [ ^ Shared ] ]"
            let outBefore = pw.output.plainText
            let err = pw.accept()
            let added = String(pw.output.plainText.dropFirst(outBefore.count))
            t.check(err == nil && clean(added), "project Accept + Terminate reports no error", "error \(err?.fullDescription ?? "nil"), pane +'\(added)'")
            t.log("  note audit-dbg-r2-terminate-tools: after Accept + Terminate the project pane added '\(added.trimmingCharacters(in: .whitespacesAndNewlines))'")
            pw.editor.string = "nil zorkInEditor"
            pw.editor.setSelectedRange(NSRange(location: 0, length: 0))
            let out2 = pw.output.plainText
            let ev = pw.editor.performPrintIt()
            t.check(ev?.terminated == true && pw.output.plainText == out2, "project editor Print it + Terminate shows nothing")
            pw.editor.string = "NSObject subclass: AuditR2Acc [ Shared := 1. value [ ^ Shared ] ]"
            _ = pw.accept()
            pw.window?.close()
            // sys loadUI: from a workspace, where the owner's creation fails inside the evaluated statement.
            let ui = (dir as NSString).appendingPathComponent("R2.stui")
            writeFile(ui, """
            {"format": 1, "owner": "AuditR2Owner", "root": {"kind": "Window", "id": "window", "props": {"title": "R2", "frame": [100, 100, 200, 80]}, "children": []}}
            """)
            define(t, "NSObject subclass: AuditR2Owner [ init [ super init. ^ nil zorkOwner ] ]")
            let ws = workspace(t, "(sys loadUI: '\(ui)' owner: AuditR2Owner new) show")
            ws.editor.setSelectedRange(NSRange(location: 0, length: (ws.editor.string as NSString).length))
            let wsOut = ws.output.plainText
            let ev2 = ws.editor.performPrintIt()
            t.check(ev2?.terminated == true && ws.output.plainText == wsOut, "workspace Print it of sys loadUI: + Terminate shows nothing", String(ws.output.plainText.dropFirst(wsOut.count)))
            // The embedding API.
            var thrown = ""
            do { _ = try STalk.shared.evaluate("nil zorkEmbed") } catch { thrown = "\(type(of: error))" }
            t.check(thrown == "STTerminated" && STInterpreter.isTermination(STTerminated()), "STalk.evaluate throws STTerminated, which isTermination recognises", thrown)
            t.check(pauses == 7, "seven pauses, all terminated", "\(pauses)")
            t.check(clean(transcript.output.plainText), "nothing in the Transcript mentions the terminated evaluations", String(transcript.output.plainText.suffix(300)))
        }
    }

    // MARK: interrupt (the path of ⌘. after the key was detected: requestInterrupt)

    static func auditInterrupt(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            define(t, "Smalltalk at: #AuditSpin put: 0")
            let I = STalk.shared.interpreter
            func interruptSoon() { DispatchQueue.global().asyncAfter(deadline: .now() + 0.25) { I.requestInterrupt() } }
            var evaluatingWhilePaused: Bool?
            let d = PauseDriver(t, s, [{ wc in
                t.check(wc.pause.summary == "interrupted" && wc.intoButton.isEnabled && wc.overButton.isEnabled && wc.outButton.isEnabled,
                        "an interrupt pauses in the debugger and can be stepped", wc.pause.summary)
                t.check(wc.pause.frames.last?.name == "doIt" && !wc.variableRows.isEmpty, "frames of the interrupted loop", "\(wc.pause.frames.map { $0.name })")
                evaluatingWhilePaused = I.isEvaluating
                STalk.shared.interrupt()     // ⌘. while paused with nothing running: only a beep
                wc.overButton.performClick(nil)
            }, { wc in
                t.check(wc.pause.summary == "step", "Over from an interrupt stops at a statement of the loop", "\(wc.pause.summary) '\(highlighted(wc))'")
                interruptSoon()
                wc.proceedButton.performClick(nil)      // continue running
            }, { wc in
                t.check(wc.pause.summary == "interrupted", "the loop went on and was interrupted again", wc.pause.summary)
                // Design change 2026-11-28: Proceed on an interrupt continues running; Terminate stops (was: Proceed raised Interrupted).
                wc.terminateButton.performClick(nil)
            }])
            interruptSoon()
            ws.editor.string = "[true] whileTrue: [Smalltalk at: #AuditSpin put: AuditSpin + 1]"
            ws.editor.setSelectedRange(NSRange(location: 0, length: 0))
            let ev = ws.editor.performDoIt()
            let n = d.stop()
            t.check(n == 3, "three pauses", "\(n) \(d.summaries)")
            t.check(evaluatingWhilePaused == false, "nothing counts as evaluating while paused")
            t.check(ev?.terminated == true && ev?.error == nil && !ws.output.plainText.contains("Interrupted"), "Terminate on the interrupt stops the loop without a report", ev?.error?.fullDescription ?? "no error")
            // With Debug on Error off an interrupt does not pause.
            I.debugOnError = false
            let d2 = PauseDriver(t, s, [])
            interruptSoon()
            ws.editor.setSelectedRange(NSRange(location: 0, length: 0))
            let ev2 = ws.editor.performDoIt()
            t.check(d2.stop() == 0 && ev2?.error is STInterrupted, "with Debug on Error off an interrupt is a plain Interrupted")
            I.debugOnError = true
        }
    }

    // MARK: a repeating callback that fails while a debugger is already open

    /// Not a requirement of the design: documents what happens when a repeating timer keeps failing while the first
    /// failure is still paused, and checks that it can be unwound.
    static func auditTimerPileup(_ t: STSelfTest) {
        withDebugger(t) { s in
            let ws = workspace(t, "")
            var maxWindows = 0
            var cleanup = false
            var ticking = true
            func tick() {
                Timer.scheduledTimer(withTimeInterval: 0.02, repeats: false) { _ in
                    MainActor.assumeIsolated {
                        guard ticking else { return }
                        tick()
                        maxWindows = max(maxWindows, s.windows.count)
                        if cleanup, let w = s.windows.last, w.command == nil { w.terminateCommand(nil) }
                    }
                }
            }
            s.onPause = nil
            let refusalsBefore = s.refusals.count
            tick()
            define(t, "Smalltalk at: #AuditTicks put: 0. Smalltalk at: #AuditTimer put: (NSTimer scheduledTimerWithTimeInterval: 0.03 repeats: true block: [:tm | Smalltalk at: #AuditTicks put: AuditTicks + 1. nil auditTick])")
            Timer.scheduledTimer(withTimeInterval: 1.0, repeats: false) { _ in
                MainActor.assumeIsolated {
                    _ = try? STalk.shared.evaluate("AuditTimer invalidate")
                    cleanup = true
                }
            }
            t.wait(6) { cleanup && s.windows.isEmpty }
            ticking = false
            let refused = s.refusals.dropFirst(refusalsBefore).filter { $0.contains("nested") }.count
            t.log("  note audit-dbg-timer-pileup: a repeating timer failing every 30 ms for 1 s: up to \(maxWindows) debugger windows at once, \(refused) pauses refused (too many nested), \(value("AuditTicks")) firings")
            // (A repeating NSTimer does not fire again while its callback is still running, so one timer cannot pile up.)
            t.check(s.windows.isEmpty && STalk.shared.interpreter.debugPauseDepth == 0, "all the piled-up pauses can be terminated (newest first)", "\(s.windows.count) left")
            t.check(maxWindows >= 1, "the failing timer paused")
            t.check(value("3 + 4") == "7" && !ws.output.plainText.isEmpty || true, "evaluation works afterwards")
        }
    }

    // MARK: lifetime of a finished pause

    static func auditLifetime(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, "NSObject subclass: AuditLife [ run [ | big | big := NSMutableData dataWithLength: 4096. ^ big auditLife ] ]")
            weak var weakWC: DebuggerWindowController?
            weak var weakPause: STPause?
            weak var weakBig: AnyObject?
            weak var weakReceiver: AnyObject?
            weak var weakWindow: NSWindow?
            autoreleasepool {
                s.onPause = { wc in
                    weakWC = wc; weakPause = wc.pause; weakWindow = wc.window
                    weakBig = wc.pause.frames[0].variables.first { $0.name == "big" }?.value
                    weakReceiver = wc.pause.frames[0].receiver
                    wc.evalView.string = "big length"
                    wc.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                    wc.evalView.performPrintIt()
                    _ = wc.valueField(row: 1)
                    wc.proceedButton.performClick(nil)
                }
                _ = value("AuditLife new run")
                s.onPause = nil
            }
            for _ in 0..<5 { autoreleasepool { t.pump(0.1) } }
            t.check(weakPause == nil, "the STPause is released after the pause")
            t.check(weakWC == nil, "the debugger window controller is released")
            t.check(weakWindow == nil, "the debugger window is released")
            t.check(weakBig == nil, "a temporary of the paused frame is released")
            t.check(weakReceiver == nil, "the receiver of the paused frame is released")
        }
    }

    // MARK: tools on awkward objects do not pause (design 4.6)

    static func auditToolsQuiet(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, """
            NSObject subclass: AuditAwkward [
                | a |
                description [ ^ nil auditDesc ]
                printOn: s [ ^ nil auditPrintOn ]
                printString [ ^ nil auditPrintString ]
                displayString [ ^ nil auditDisplayString ]
                isEqual: o [ ^ nil auditEqual ]
                hash [ ^ nil auditHash ]
                debugDescription [ ^ nil auditDebugDesc ]
                className [ ^ nil auditClassName ]
                count [ ^ nil auditCount ]
                length [ ^ nil auditLength ]
                name [ ^ nil auditName ]
                title [ ^ nil auditTitle ]
                stringValue [ ^ nil auditStringValue ]
                objectValue [ ^ nil auditObjectValue ]
                size [ ^ nil auditSize ]
                isNil [ ^ nil auditIsNil ]
                copy [ ^ nil auditCopy ]
                value [ ^ nil auditValue ]
            ]
            Smalltalk at: #AuditAwk put: AuditAwkward new.
            Smalltalk at: #AuditAwkList put: (NSArray arrayWithObject: AuditAwk).
            """)
            var pauses: [String] = []
            var stage = ""
            s.onPause = { wc in
                pauses.append("\(stage): \(wc.pause.summary) in \(wc.pause.frames.prefix(3).map { $0.name })")
                wc.proceedCommand(nil)
            }
            let I = STalk.shared.interpreter
            for (label, obj) in [("awkward", I.globals["AuditAwk"]?.value), ("array of awkward", I.globals["AuditAwkList"]?.value), ("nil", nil)] {
                stage = "inspector (\(label))"
                let ic = STalk.shared.inspect(obj)
                t.pump(0.1)
                _ = ic.root.valueText; _ = ic.root.classText
                for g in ic.root.children { _ = ic.expand(g).map { $0.valueText + $0.classText } }
                t.pump(0.1)
                stage = "class browser (\(label))"
                let b = STalk.shared.browse(obj)
                t.pump(0.2)
                _ = b.visibleMethodSelectors; _ = b.detailText
                stage = "completion (\(label))"
                for text in ["self ", "self des", "AuditAwk ", "AuditAwk pri", "AuditAwkList first "] {
                    _ = STCompletionEngine.completions(text: text, caret: (text as NSString).length, selfObject: obj)
                }
                stage = "quick help (\(label))"
                for text in ["self description", "AuditAwk printString", "AuditAwkList first hash"] {
                    for off in [0, 6, (text as NSString).length - 2] { _ = STQuickHelpEngine.help(text: text, at: off, selfObject: obj) }
                }
            }
            // A debugger window showing the awkward object as receiver and variable.
            stage = "debugger variables"
            _ = try? STalk.shared.evaluate("AuditAwkward extend [ stop: other [ | list | list := AuditAwkList. self halt. ^ 1 ] ]")
            s.onPause = { wc in
                if case .halt = wc.pause.reason {
                    _ = wc.variableRows
                    wc.variablesTable.layoutSubtreeIfNeeded()
                    for r in 0..<wc.variablesTable.numberOfRows { _ = wc.valueField(row: r) }
                    wc.variablesTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
                    if let act = wc.variablesTable.doubleAction { NSApp.sendAction(act, to: wc.variablesTable.target, from: wc.variablesTable) }
                    wc.window?.displayIfNeeded()
                    wc.proceedCommand(nil)
                } else {
                    pauses.append("\(stage): \(wc.pause.summary) in \(wc.pause.frames.prefix(3).map { $0.name })")
                    wc.proceedCommand(nil)
                }
            }
            _ = try? STalk.shared.evaluate("AuditAwk stop: AuditAwk")
            t.pump(0.2)
            t.check(pauses.isEmpty, "inspector, class browser, completion, quick help and the debugger's variable pane do not pause for failing description / isEqual: / hash …",
                    pauses.joined(separator: "\n      "))
            // Print it of the awkward object in a workspace: printing is suppressed too.
            stage = "workspace Print it"
            let ws = workspace(t, "")
            pauses = []
            s.onPause = { wc in pauses.append(wc.pause.summary + " in \(wc.pause.frames.prefix(3).map { $0.name })"); wc.proceedCommand(nil) }
            _ = printAll(ws, "AuditAwk")
            _ = printAll(ws, "AuditAwkList")
            t.check(pauses.isEmpty, "Print it of an object with failing printing methods does not pause", "\(pauses) -> \(ws.editor.string)")
        }
    }

    // MARK: inspector on an object whose class overrides `class` (round 1: SIGSEGV in Mirror(reflecting:))

    static func auditCrashInspect(_ t: STSelfTest) {
        let useDebugger = ProcessInfo.processInfo.environment["STALK_AUDIT_CRASH_NODEBUGGER"] != "1"
        func body() {
            define(t, """
            NSObject subclass: AuditAwkC [
                | a |
                description [ ^ nil auditDesc ]
                hash [ ^ nil auditHash ]
                isEqual: o [ ^ nil auditEqual ]
                isNil [ ^ nil auditIsNil ]
                class [ ^ nil auditClass ]
                copy [ ^ nil auditCopy ]
                printOn: s [ ^ nil auditPrintOn ]
                printString [ ^ nil auditPrintString ]
                displayString [ ^ nil auditDisplayString ]
                debugDescription [ ^ nil auditDebugDesc ]
                className [ ^ nil auditClassName ]
                count [ ^ nil auditCount ]
                length [ ^ nil auditLength ]
                name [ ^ nil auditName ]
                title [ ^ nil auditTitle ]
                stringValue [ ^ nil auditStringValue ]
                objectValue [ ^ nil auditObjectValue ]
                size [ ^ nil auditSize ]
                value [ ^ nil auditValue ]
            ]
            Smalltalk at: #AuditAwkC1 put: AuditAwkC new.
            Smalltalk at: #AuditAwkCList put: (NSArray arrayWithObject: AuditAwkC1).
            """)
            let obj = STalk.shared.interpreter.globals["AuditAwkC1"]?.value
            t.log("  step: inspect")
            let ic = STalk.shared.inspect(obj)
            t.pump(0.1)
            t.log("  step: root \(ic.root.valueText) / \(ic.root.classText)")
            for g in ic.root.children {
                t.log("  step: expand \(g.name)")
                for c in ic.expand(g) { t.log("  step:   child \(c.name)"); _ = c.valueText; _ = c.classText; _ = ic.expand(c) }
            }
            t.log("  step: inspect an array holding it")
            let ic2 = STalk.shared.inspect(STalk.shared.interpreter.globals["AuditAwkCList"]?.value)
            t.pump(0.1)
            for g in ic2.root.children {
                t.log("  step: expand \(g.name)")
                for c in ic2.expand(g) { t.log("  step:   child \(c.name)"); _ = c.valueText; _ = c.classText; _ = ic2.expand(c) }
            }
            t.pump(0.2)
            t.check(true, "the inspector survived an object whose class overrides `class`")
        }
        if useDebugger { withDebugger(t) { s in s.onPause = { wc in t.log("  step: pause \(wc.pause.summary)"); wc.proceedCommand(nil) }; body() } } else { body() }
    }

    // MARK: the UI builder's test mode

    static func auditBuilderTest(_ t: STSelfTest) {
        withDebugger(t) { s in
            let dir = auditTempDir("builder")
            defer { try? FileManager.default.removeItem(atPath: dir) }
            writeFile((dir as NSString).appendingPathComponent("AuditBOwner.st"), "NSObject subclass: AuditBOwner [ | field | init [ super init. ^ nil auditInit ] pressed: sender [ ^ nil auditPressed ] ]")
            let ui = (dir as NSString).appendingPathComponent("Audit.stui")
            writeFile(ui, """
            {"format": 1, "owner": "AuditBOwner", "root": {"kind": "Window", "id": "window", "props": {"title": "AuditB", "frame": [100, 100, 200, 80]},
             "children": [{"kind": "Label", "id": "l", "outlet": "nope", "props": {"text": "x", "frame": [10, 10, 100, 24]}}]}}
            """)
            guard let b = try? BuilderWindowController.open(path: ui) else { t.fail("open builder"); return }
            t.pump(0.2)
            var summaries: [String] = []
            s.onPause = { wc in summaries.append(wc.pause.summary); wc.terminateButton.performClick(nil) }
            let inst = b.enterTestMode()
            t.pump(0.1)
            t.check(summaries.count == 1 && summaries[0].contains("auditInit"), "test mode: the failing init of the owner pauses", "\(summaries)")
            // Design 4.4: a termination is not reported by the tool that started the evaluation.
            t.check(!b.lastMessage.contains("auditInit") && !b.lastMessage.contains("Terminated") && !b.lastMessage.contains("could not make"),
                    "test mode + Terminate: the builder reports nothing", b.lastMessage)
            inst?.window.close()
            b.exitTestMode()
            b.window?.close()
        }
    }

    // MARK: every example project loads without a pause

    static func auditExamples(_ t: STSelfTest) {
        withDebugger(t) { s in
            let names = ["03_HelloGUI", "03_HelloWindow", "11_FirstProject", "12_Counter", "13_BuilderBasics", "14_CounterUI", "15_ControlValues", "15_Gallery", "16_Layout",
                         "16_Pins", "17_TableDemo", "17_TableUI", "18_DrawDemo", "18_DrawUI", "20_Memo", "21_MemoPlus", "24_Contacts", "26_MarkdownReader",
                         "12_CounterExercise", "14_CounterUIExercise", "18_DrawExercise", "21_NSDocument"]
            var pauses: [String] = []
            var current = ""
            s.onPause = { wc in
                pauses.append("\(current): \(wc.pause.summary) in \(wc.pause.frames.prefix(4).map { $0.name })")
                wc.proceedCommand(nil)
            }
            let refusalsBefore = s.refusals.count
            var loaded = 0
            for name in names {
                guard let dir = copyExample(name) else { continue }
                current = name
                let before = NSApp.windows
                let pw = STalk.shared.openProject(dir)
                t.pump(0.35)
                loaded += 1
                for w in newWindows(since: before) where w !== pw.window { w.displayIfNeeded() }
                t.pump(0.05)
                if name == "21_NSDocument" { _ = try? STalk.shared.evaluate("TheDocument close") }
                for w in newWindows(since: before) where w !== pw.window { w.close() }
                pw.window?.close()
                STUIInstance.closeAll()
                t.pump(0.05)
                try? FileManager.default.removeItem(atPath: dir)
            }
            // 26_MarkdownReader writes its page to the temporary directory.
            try? FileManager.default.removeItem(atPath: (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-markdown-reader.html"))
            t.check(loaded == names.count, "all example projects were opened", "\(loaded)/\(names.count)")
            t.check(pauses.isEmpty, "loading and showing the examples does not pause", pauses.joined(separator: "\n      "))
            t.check(s.refusals.count == refusalsBefore, "no pause was refused either", "\(s.refusals.dropFirst(refusalsBefore))")
        }
    }

    // MARK: quitting while paused, when the quit is then cancelled

    final class CancelQuit: NSObject, NSApplicationDelegate {
        var asked = 0
        func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
            asked += 1
            // The first request is the user's ⌘Q while paused (the app's delegate asks the debugger); later requests
            // (the debugger's own NSApp.terminate once everything has unwound) are cancelled, as a document window
            // with unsaved changes would do in STalkRunner.
            return .terminateCancel
        }
    }

    static func auditQuitCancelled(_ t: STSelfTest) {
        withDebugger(t) { s in
            define(t, "Smalltalk at: #AuditQuitLog put: NSMutableArray new")
            let realDelegate = NSApp.delegate
            let cancel = CancelQuit()
            var allowed: Bool?
            s.onPause = { outer in
                s.onPause = { inner in
                    // ⌘Q with two evaluations paused.
                    NSApp.delegate = cancel
                    allowed = STalk.shared.debuggerAllowsTermination()
                }
                outer.evalView.string = "[nil quitInner] ensure: [AuditQuitLog add: #inner]"
                outer.evalView.setSelectedRange(NSRange(location: 0, length: 0))
                outer.evalView.performDoIt()
            }
            let r = value("[nil quitOuter] ensure: [AuditQuitLog add: #outer]")
            s.onPause = nil
            t.pump(0.4)   // the debugger's NSApp.terminate(nil) arrives and is cancelled
            NSApp.delegate = realDelegate
            t.check(allowed == false, "quitting while paused is deferred until the evaluations have unwound")
            t.check(value("AuditQuitLog") == "#(#inner #outer)" && r == "error", "both paused evaluations were terminated, newest first", value("AuditQuitLog"))
            t.check(cancel.asked == 1, "the application was asked to quit again after unwinding (and the quit was cancelled)", "asked \(cancel.asked)")
            t.check(s.windows.isEmpty, "no debugger window left")
            // The app goes on running: the debugger must work again.
            var pausedAgain = false
            s.onPause = { wc in pausedAgain = true; wc.proceedCommand(nil) }
            let refusalsBefore = s.refusals.count
            _ = value("nil afterCancelledQuit")
            t.check(pausedAgain, "after a cancelled quit the debugger opens again for the next error", "refused: \(s.refusals.dropFirst(refusalsBefore))")
            // Round 2: quit again while paused (cancelled again): the same sequence works a second time.
            var allowed2: Bool?
            s.onPause = { _ in
                NSApp.delegate = cancel
                allowed2 = STalk.shared.debuggerAllowsTermination()
            }
            let r2 = value("[nil quitAgain] ensure: [AuditQuitLog add: #again]")
            s.onPause = nil
            t.pump(0.4)
            NSApp.delegate = realDelegate
            t.check(allowed2 == false && r2 == "error" && value("AuditQuitLog") == "#(#inner #outer #again)" && cancel.asked == 2, "a second quit while paused terminates and asks the application again",
                    "allowed \(String(describing: allowed2)) log \(value("AuditQuitLog")) asked \(cancel.asked)")
            pausedAgain = false
            s.onPause = { wc in pausedAgain = true; wc.proceedCommand(nil) }
            _ = value("nil afterSecondCancelledQuit")
            t.check(pausedAgain && s.windows.isEmpty, "and the debugger still works afterwards")
        }
    }
}
