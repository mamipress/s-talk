import Foundation
import STalkCore

// Debugger core checks (STAGE6-DEBUGGER-DESIGN 7.1), driven by a scripted delegate (no windows).

/// Answers every pause with a scripted command and records what it saw.
final class ScriptedDebugger: STDebugDelegate {
    struct Record: CustomStringConvertible {
        let summary: String
        let level: Int
        let frames: [String]
        /// Source text of what frame 0 is executing.
        let snippet: String
        /// "name=printString" of frame 0's variables.
        let vars: [String]
        let canResume: Bool
        var description: String { "[\(level)] \(summary) at '\(snippet)' in \(frames) vars \(vars)" }
    }
    private unowned let interp: STInterpreter
    var records: [Record] = []
    var answer: (STPause, Int) -> STDebugCommand
    var cannotPause: String?
    var limit = 30

    init(_ I: STInterpreter, _ answer: @escaping (STPause, Int) -> STDebugCommand) {
        interp = I
        self.answer = answer
        I.debugDelegate = self
    }

    func interpreter(_ I: STInterpreter, pausedWith p: STPause) -> STDebugCommand {
        let f0 = p.frames.first
        records.append(Record(summary: p.summary, level: p.level, frames: p.frames.map { $0.name },
                              snippet: f0.map { $0.source.text($0.offsets.lowerBound, $0.offsets.upperBound) } ?? "",
                              vars: f0?.variables.map { "\($0.name)=\(I.printString($0.value))" } ?? [], canResume: p.canResume))
        if records.count > limit { return .terminate }   // a broken script must not loop forever
        return answer(p, records.count - 1)
    }

    func interpreterCannotPause(_ I: STInterpreter) -> String? { cannotPause }

    var trace: String { records.map { $0.description }.joined(separator: "\n") }
}

/// A fresh interpreter whose callback errors and warnings are collected.
final class DebugFixture {
    let I = STInterpreter()
    var handled: [String] = []
    var warnings: [String] = []
    var transcript = ""
    init(_ setup: String = "") {
        I.errorHandler = { [unowned self] in self.handled.append($0.fullDescription) }
        I.warningHandler = { [unowned self] in self.warnings.append($0) }
        I.transcriptOutput = { [unowned self] in self.transcript += $0 }
        if !setup.isEmpty { _ = try? I.evaluate(setup, name: "setup") }
    }
    /// Value printString, "error <description>" or "terminated".
    func run(_ src: String) -> String {
        do { return I.printString(try I.evaluate(src, name: "doIt")) } catch let e as STTerminated {
            _ = e; return "terminated"
        } catch let e as STError { return "error " + e.fullDescription } catch { return "error \(error)" }
    }
}

func expect(_ problems: inout [String], _ ok: Bool, _ what: @autoclosure () -> String) { if !ok { problems.append(what()) } }

func debuggerCheck(_ name: String, _ body: () throws -> [String]) {
    runnerCheck("debugger " + name) {
        let p = try body()
        return (p.isEmpty, p.joined(separator: "\n"))
    }
}

func runDebuggerChecks() {
    // 1. Pause on error: frames method -> block -> method -> doIt, position, variables.
    debuggerCheck("1 pause on error: frames, position, variables") {
        let f = DebugFixture("""
        NSObject subclass: DbgA [
            | count |
            run: n [ | t | t := n * 2. #(1) do: [:e | self inner: e + t] ]
            inner: x [ | y | y := x. count := 7. ^ y foo ]
        ]
        """)
        var seen: [STDebugFrame] = []
        var blockVars: [String] = []
        let d = ScriptedDebugger(f.I) { p, _ in
            seen = p.frames
            blockVars = p.frames[1].variables.map { "\($0.name):\($0.kind)=\(f.I.printString($0.value))" }
            return .proceed
        }
        let r = f.run("DbgA new run: 5")
        var p: [String] = []
        expect(&p, d.records.count == 1, "one pause, got \(d.trace)")
        guard let rec = d.records.first else { return p }
        expect(&p, rec.summary == "MessageNotUnderstood: 11 does not understand #foo", "summary \(rec.summary)")
        expect(&p, rec.frames == ["DbgA>>inner:", "[] in DbgA>>run:", "DbgA>>run:", "doIt"], "frames \(rec.frames)")
        expect(&p, rec.snippet == "foo", "position '\(rec.snippet)'")
        expect(&p, rec.vars.dropFirst() == ["x=11", "y=11", "count=7"] && rec.vars[0].hasPrefix("self=<DbgA"), "frame 0 variables \(rec.vars)")
        expect(&p, blockVars.dropFirst() == ["e:argument=1", "n:outer=5", "t:outer=10", "count:instanceVariable=7"], "block variables \(blockVars)")
        expect(&p, seen.map { $0.isMethod } == [true, false, true, false] && seen[1].isBlock && seen[3].isDoIt, "frame kinds")
        expect(&p, seen.first?.method?.selector == "inner:" && seen.first?.line == 4, "method and line of frame 0")
        expect(&p, seen.allSatisfy { !$0.isValid }, "frames are invalid after the pause")
        expect(&p, r == "error MessageNotUnderstood: 11 does not understand #foo", "result \(r)")
        return p
    }

    // 2. proceed gives the same error and the same report as no debugger.
    debuggerCheck("2 proceed: same error and same report as without a debugger") {
        let setup = "NSObject subclass: DbgB [ boom [ ^ 1 / 0 ] ]"
        let plain = DebugFixture(setup), dbg = DebugFixture()
        let d = ScriptedDebugger(dbg.I) { _, _ in .proceed }
        let a = plain.run("DbgB new boom"), b = dbg.run("DbgB new boom")
        var p: [String] = []
        expect(&p, a == b && a.hasPrefix("error ZeroDivide"), "doIt: \(a) vs \(b)")
        // A callback with no enclosing foreign call reports to the error handler.
        let obj = try plain.I.evaluate("DbgB new")
        plain.I.callbackSend(obj, "boom", [])
        dbg.I.callbackSend(obj, "boom", [])
        expect(&p, plain.handled == dbg.handled && plain.handled.count == 1, "callback reports \(plain.handled) vs \(dbg.handled)")
        expect(&p, d.records.count == 2, "two pauses \(d.trace)")
        // Backtraces are the same too.
        do { _ = try plain.I.evaluate("DbgB new boom") } catch let e as STError {
            do { _ = try dbg.I.evaluate("DbgB new boom") } catch let e2 as STError { expect(&p, e.report == e2.report, "reports differ:\n\(e.report)\n\(e2.report)") }
        }
        return p
    }

    // 3. Fix and continue: redefine while paused, restart the frame.
    debuggerCheck("3 fix and continue: redefine the method, restart the frame") {
        let f = DebugFixture("NSObject subclass: DbgFix [ total: n [ ^ (self part: n) + 1 ] part: n [ ^ n / 0 ] ]")
        let d = ScriptedDebugger(f.I) { p, _ in
            do { try f.I.evaluate("NSObject subclass: DbgFix [ total: n [ ^ (self part: n) + 1 ] part: n [ ^ n * 10 ] ]") } catch { print("redefine failed: \(error)") }
            return .restart(p.frames[0])
        }
        var p: [String] = []
        let r = f.run("DbgFix new total: 5")
        expect(&p, r == "51" && d.records.count == 1, "result \(r), \(d.trace)")
        expect(&p, d.records.first?.frames.first == "DbgFix>>part:", "paused in part: \(d.trace)")
        // A missing method: define it while paused, restart the sending frame.
        let g = DebugFixture("NSObject subclass: DbgDnu [ go [ | a | a := 1. ^ self missing + a ] ]")
        let d2 = ScriptedDebugger(g.I) { p, _ in
            _ = try? g.I.evaluate("NSObject subclass: DbgDnu [ go [ | a | a := 1. ^ self missing + a ] missing [ ^ 41 ] ]")
            return .restart(p.frames[0])
        }
        let r2 = g.run("DbgDnu new go")
        expect(&p, r2 == "42" && d2.records.count == 1 && d2.records[0].summary.contains("does not understand #missing"), "DNU: \(r2), \(d2.trace)")
        // Restart of a block frame and of the doIt.
        let h = DebugFixture("tries := 0")
        let d3 = ScriptedDebugger(h.I) { p, _ in .restart(p.frames.last!) }
        let r3 = h.run("(tries := tries + 1) < 3 ifTrue: [nil foo]. tries")
        expect(&p, r3 == "3" && d3.records.count == 2, "doIt restart: \(r3), \(d3.trace)")
        let d4 = ScriptedDebugger(h.I) { p, _ in .restart(p.frames[0]) }
        _ = d4
        let r4 = h.run("tries := 0. [:k | tries := tries + k. tries < 3 ifTrue: [nil bar]. tries] value: 1")
        expect(&p, r4 == "3", "block restart keeps its arguments: \(r4)")
        return p
    }

    // 4. returnValue: the chosen frame answers the value, its caller continues.
    debuggerCheck("4 returnValue from a frame") {
        let f = DebugFixture("NSObject subclass: DbgRet [ total: n [ ^ (self part: n) + 1 ] part: n [ ^ n / 0 ] ]")
        var target = 0
        var value: AnyObject? = makeNumber(100)
        let d = ScriptedDebugger(f.I) { p, _ in .returnValue(p.frames[target], value) }
        var p: [String] = []
        let r = f.run("DbgRet new total: 5")
        expect(&p, r == "101", "return from part: \(r)")
        target = 1; value = makeNumber(7)
        let r2 = f.run("(DbgRet new total: 5) * 2")
        expect(&p, r2 == "14", "return from total: \(r2)")
        target = 2; value = "whole" as NSString
        let r3 = f.run("(DbgRet new total: 5) * 2")
        expect(&p, r3 == "'whole'", "return from the doIt: \(r3)")
        expect(&p, d.records.count == 3, d.trace)
        return p
    }

    // 5. terminate: ensure: runs, on: Error / on: Exception do not catch, nothing is reported.
    debuggerCheck("5 terminate: ensure: runs, handlers do not catch, no report") {
        let f = DebugFixture("Exception subclass: DbgExc [ ]. NSObject subclass: DbgTerm [ boom [ ^ nil zork ] ]. log := NSMutableArray new")
        let d = ScriptedDebugger(f.I) { _, _ in .terminate }
        var p: [String] = []
        let r1 = f.run("[[[DbgExc signal: 'x'] on: Error do: [:e | #wrong]] ensure: [log add: #ens1]] on: Error do: [:e | #caught]")
        let r2 = f.run("[[self halt] ensure: [log add: #ens2]] on: Exception do: [:e | #caught]")
        let r3 = f.run("[[3 halt: 'stop'] ifCurtailed: [log add: #curtailed]] on: Error do: [:e | #caught]")
        expect(&p, [r1, r2, r3] == ["terminated", "terminated", "terminated"], "results \([r1, r2, r3])")
        expect(&p, f.run("log") == "#(#ens1 #ens2 #curtailed)", "log \(f.run("log"))")
        let obj = try f.I.evaluate("DbgTerm new")
        f.I.callbackSend(obj, "boom", [])
        expect(&p, f.handled.isEmpty && f.warnings.isEmpty && f.transcript.isEmpty, "reported: \(f.handled) \(f.warnings) '\(f.transcript)'")
        expect(&p, d.records.count == 4, d.trace)
        expect(&p, f.run("3 + 4") == "7", "evaluation works afterwards")
        return p
    }

    // 6. Handlers: no pause when a handler catches; pass / outer / signal without an outer handler pause.
    debuggerCheck("6 handlers: matching handlers do not pause; pass, outer, signal do") {
        let f = DebugFixture("n := 0")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        var p: [String] = []
        let quiet: [(String, String)] = [
            ("[1/0] on: ZeroDivide do: [:e | -1]", "-1"),
            ("[nil foo] on: ZeroDivide, MessageNotUnderstood do: [:e | -2]", "-2"),
            ("[#() objectAtIndex: 3] on: Error do: [:e | -3]", "-3"),
            ("[[1/0] on: ZeroDivide do: [:e | e pass]] on: ZeroDivide do: [:e | 9]", "9"),
            ("[[1/0] on: ZeroDivide do: [:e | e outer]] on: Error do: [:e | 10]", "10"),
            ("n := 0. [n := n + 1. n < 3 ifTrue: [1/0]. n] on: ZeroDivide do: [:e | e retry]", "3"),
            ("[1/0] on: ZeroDivide do: [:e | e return: 5]", "5"),
            ("[#(1 2) enumerateObjectsUsingBlock: [:o :i :s | nil foo]] on: MessageNotUnderstood do: [:e | 11]", "11"),
            ("[[1/0] value] on: ZeroDivide do: [:e | 12]", "12"),
        ]
        for (src, want) in quiet {
            let before = d.records.count
            let r = f.run(src)
            expect(&p, r == want && d.records.count == before, "\(src) => \(r), pauses \(d.records.count - before)")
        }
        let loud: [(String, String)] = [
            ("[1/0] on: MessageNotUnderstood do: [:e | 0]", "ZeroDivide: division by zero"),
            ("[1/0] on: ZeroDivide do: [:e | e pass]", "ZeroDivide: division by zero"),
            ("[1/0] on: ZeroDivide do: [:e | e outer]", "ZeroDivide: division by zero"),
            ("[1/0] on: ZeroDivide do: [:e | e signal]", "ZeroDivide: division by zero"),
            ("[1/0] on: ZeroDivide do: [:e | nil bar]", "MessageNotUnderstood: nil does not understand #bar (sending messages to nil is an error)"),
        ]
        for (src, want) in loud {
            let before = d.records.count
            let r = f.run(src)
            expect(&p, r == "error " + want && d.records.count == before + 1 && d.records.last?.summary == want,
                   "\(src) => \(r), pauses \(d.records.count - before): \(d.records.last?.description ?? "")")
        }
        return p
    }

    // 7. halt / halt: / sys halt.
    debuggerCheck("7 halt, halt:, sys halt; no effect without a debugger") {
        let plain = DebugFixture()
        var p: [String] = []
        expect(&p, plain.run("| x | x := 1. self halt. x := x + 1. 3 halt: 'why'. sys halt. x") == "2", "no debugger: halt does nothing")
        let f = DebugFixture()
        let d = ScriptedDebugger(f.I) { _, _ in .resume }
        let r = f.run("| x | x := 1. self halt. x := x + 1. 3 halt: 'why'. sys halt. nil halt. x")
        expect(&p, r == "2", "result \(r)")
        expect(&p, d.records.map { $0.summary } == ["halt", "halt: why", "halt", "halt"], d.trace)
        expect(&p, d.records.allSatisfy { $0.canResume && $0.snippet.hasPrefix("halt") }, d.trace)
        f.I.debugOnError = false
        _ = f.run("self halt")
        expect(&p, d.records.count == 5, "halt pauses with debugOnError off")
        expect(&p, f.run("1/0").hasPrefix("error ZeroDivide") && d.records.count == 5, "errors do not pause with debugOnError off")
        return p
    }

    // 8. Stepping.
    debuggerCheck("8 step into / over / out") {
        let f = DebugFixture("""
        NSObject subclass: DbgStep [
            a [ | x |
                self halt.
                x := self b.
                x := x + 1.
                ^ x ]
            b [ | y |
                y := 10.
                ^ y ]
            loop [ | s |
                s := 0.
                self halt.
                1 to: 2 do: [:i |
                    s := s + i].
                s > 0 ifTrue: [
                    s := s * 10].
                #(5) do: [:e |
                    s := s + e].
                ^ s ]
        ]
        """)
        var script: [STDebugCommand] = [.stepOver, .stepInto, .stepOver, .stepOver, .stepOut]
        let d = ScriptedDebugger(f.I) { _, i in i < script.count ? script[i] : .resume }
        var p: [String] = []
        let r = f.run("DbgStep new a")
        let got = d.records.map { "\($0.frames[0]):\($0.snippet)" }
        let want = ["DbgStep>>a:halt", "DbgStep>>a:x := self b", "DbgStep>>b:y := 10", "DbgStep>>b:^ y", "DbgStep>>a:x := x + 1"]
        expect(&p, got == want, "a: \(got)")
        expect(&p, r == "11", "a result \(r)")
        expect(&p, d.records.dropFirst().allSatisfy { $0.summary == "step" }, "reasons")
        d.records = []
        script = [.stepOver, .stepInto, .stepOver, .stepOver, .stepInto, .stepOver, .stepInto, .stepOut]
        let r2 = f.run("DbgStep new loop")
        let got2 = d.records.map { "\($0.frames[0]):\($0.snippet)" }
        let want2 = ["DbgStep>>loop:halt", "DbgStep>>loop:1 to: 2 do: [:i |\n            s := s + i]", "DbgStep>>loop:s := s + i", "DbgStep>>loop:s := s + i",
                     "DbgStep>>loop:s > 0 ifTrue: [\n            s := s * 10]", "DbgStep>>loop:s := s * 10", "DbgStep>>loop:#(5) do: [:e |\n            s := s + e]",
                     "[] in DbgStep>>loop:s := s + e", "DbgStep>>loop:^ s"]
        expect(&p, got2 == want2, "loop: \(got2)")
        expect(&p, d.records.count > 3 && d.records[3].vars.contains("i=2") && d.records[3].vars.contains("s=1"), "loop variable visible: \(d.records.count > 3 ? d.records[3].vars : [])")
        expect(&p, r2 == "35", "loop result \(r2)")
        // Error pauses cannot step: stepInto acts as proceed.
        d.records = []
        script = [.stepInto]
        expect(&p, f.run("1/0").hasPrefix("error ZeroDivide") && d.records.count == 1 && !d.records[0].canResume, "step on an error proceeds")
        // restart then step: stops at the first statement of the restarted frame.
        let g = DebugFixture("NSObject subclass: DbgStep2 [ f [ | k | k := 1. ^ k / 0 ] ]")
        var n = 0
        let d2 = ScriptedDebugger(g.I) { pz, _ in
            n += 1
            if n == 1 { return .restart(pz.frames[0], thenStep: true) }
            if n == 2 { _ = try? g.I.evaluate("NSObject subclass: DbgStep2 [ f [ | k | k := 1. ^ k / 1 ] ]"); return .restart(pz.frames[0]) }
            return .resume
        }
        let r4 = g.run("DbgStep2 new f")
        expect(&p, d2.records.count == 2 && d2.records[1].summary == "step" && d2.records[1].snippet == "k := 1", "restart and step: \(d2.trace)")
        expect(&p, r4 == "1", "restart and step result \(r4)")
        return p
    }

    // 8b. stepOver when the frame returns: the next statement in the caller.
    debuggerCheck("8b step over past the end of a frame stops in the caller") {
        let f = DebugFixture("""
        NSObject subclass: DbgStep3 [
            inner [ self halt. ^ 4 ]
            outer [ | v |
                v := self inner.
                v := v + 1.
                ^ v ]
        ]
        """)
        let d = ScriptedDebugger(f.I) { _, i in i < 2 ? .stepOver : .resume }
        let r = f.run("DbgStep3 new outer")
        let got = d.records.map { "\($0.frames[0]):\($0.snippet)" }
        var p: [String] = []
        expect(&p, got == ["DbgStep3>>inner:halt", "DbgStep3>>inner:^ 4", "DbgStep3>>outer:v := v + 1"], "\(got)")
        expect(&p, r == "5", "result \(r)")
        return p
    }

    // 9. Interrupt: pause, resume, pause again, proceed continues too (design change 2026-11-28), Terminate stops.
    // Without a debugger the interrupt raises Interrupted as before.
    debuggerCheck("9 interrupt: resume and proceed continue, terminate stops; Interrupted without a debugger") {
        let f = DebugFixture("n := 0")
        var p: [String] = []
        func interruptSoon() { Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.2); f.I.requestInterrupt() } }
        var counts: [Int] = []
        let d = ScriptedDebugger(f.I) { _, i in
            counts.append((f.I.workspaceValue("n") as? NSNumber)?.intValue ?? -1)
            switch i {
            case 0: interruptSoon(); return .resume
            case 1: interruptSoon(); return .proceed
            default: return .terminate
            }
        }
        interruptSoon()
        let r = f.run("[true] whileTrue: [n := n + 1]")
        expect(&p, r == "terminated", "result \(r)")
        expect(&p, d.records.map { $0.summary } == ["interrupted", "interrupted", "interrupted"], d.trace)
        expect(&p, d.records.allSatisfy { $0.canResume && $0.frames == ["doIt"] }, d.trace)
        expect(&p, counts.count == 3 && counts[0] < counts[1] && counts[1] < counts[2], "the loop went on after resume and after proceed: \(counts)")
        expect(&p, f.run("3 + 4") == "7", "next evaluation fine")
        let g = DebugFixture("n := 0")
        Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.2); g.I.requestInterrupt() }
        let r2 = g.run("[true] whileTrue: [n := n + 1]")
        expect(&p, r2 == "error Interrupted: evaluation interrupted", "without a debugger: \(r2)")
        return p
    }

    // 10. Across foreign calls: enumerateObjectsUsingBlock:, performSelector:, sortedArrayUsingSelector:.
    debuggerCheck("10 across foreign calls: restart / returnValue / terminate") {
        let f = DebugFixture("""
        Smalltalk at: #DbgFixed put: false.
        NSObject subclass: DbgItem [ | v | v [ ^ v ] v: x [ v := x ]
            dbgCompare: other [ <types: 'q@:@'> DbgFixed ifFalse: [nil sortBoom]. ^ v < other v ifTrue: [-1] ifFalse: [1] ] ]
        NSObject subclass: DbgFor [
            enum [ | sum | sum := 0. #(1 2) enumerateObjectsUsingBlock: [:o :i :s | DbgFixed ifFalse: [nil boom]. sum := sum + o]. ^ sum ]
            perf [ ^ (self performSelector: #inner) + 1 ]
            inner [ DbgFixed ifFalse: [nil innerBoom]. ^ 10 ]
            sort [ | a | a := {DbgItem new v: 3. DbgItem new v: 1}. ^ (a sortedArrayUsingSelector: #dbgCompare:) collect: [:x | x v] ]
        ]
        """)
        var mode = 0
        let d = ScriptedDebugger(f.I) { p, _ in
            let outer = p.frames.first { $0.isMethod && ["DbgFor>>enum", "DbgFor>>perf", "DbgFor>>sort"].contains($0.name) }!
            switch mode {
            case 0: _ = try? f.I.evaluate("Smalltalk at: #DbgFixed put: true"); return .restart(outer)
            case 1: return .returnValue(outer, makeNumber(77))
            default: return .terminate
            }
        }
        var p: [String] = []
        for (m, want) in [(0, ["3", "11", "#(1 3)"]), (1, ["77", "77", "77"]), (2, ["terminated", "terminated", "terminated"])] {
            mode = m
            var got: [String] = []
            for sel in ["enum", "perf", "sort"] {
                _ = try? f.I.evaluate("Smalltalk at: #DbgFixed put: false")
                got.append(f.run("DbgFor new \(sel)"))
            }
            expect(&p, got == want, "mode \(m): \(got)")
        }
        expect(&p, d.records.count == 9, "pauses \(d.records.count)\n\(d.trace)")
        expect(&p, d.records.first?.frames.prefix(2) == ["[] in DbgFor>>enum", "DbgFor>>enum"], "frames cross the foreign call: \(d.records.first?.frames ?? [])")
        expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "nothing reported \(f.handled) \(f.warnings)")
        expect(&p, f.run("#(1 2) inject: 0 into: [:a :b | a + b]") == "3", "evaluation works afterwards")
        return p
    }

    // 10b. A callback boundary without an enclosing foreign call (host code calling Smalltalk while Smalltalk runs):
    // restart / return / terminate of an outer frame are thrown at the next statement there.
    debuggerCheck("10b host callback inside Smalltalk: restart / return / terminate an outer frame") {
        let f = DebugFixture("""
        Smalltalk at: #DbgHostOk put: false.
        NSObject subclass: DbgHost [ run [ | r | r := 1. sys loadUI: [DbgHostOk ifFalse: [nil hostBoom]]. r := r + 1. ^ r ] ]
        """)
        f.I.hostPrimitives["loadUI:"] = { I, a in I.callbackValue(a[0] as! STBlock); return nil }
        var mode = 0
        let d = ScriptedDebugger(f.I) { p, _ in
            let outer = p.frames.first { $0.name == "DbgHost>>run" }!
            switch mode {
            case 0: _ = try? f.I.evaluate("Smalltalk at: #DbgHostOk put: true"); return .restart(outer)
            case 1: return .returnValue(outer, makeNumber(9))
            default: return .terminate
            }
        }
        var p: [String] = []
        for (m, want) in [(0, "2"), (1, "9"), (2, "terminated")] {
            mode = m
            _ = try? f.I.evaluate("Smalltalk at: #DbgHostOk put: false")
            let r = f.run("DbgHost new run")
            expect(&p, r == want, "mode \(m): \(r)")
        }
        expect(&p, d.records.count == 3 && d.records[0].frames.prefix(2) == ["[] in DbgHost>>run", "DbgHost>>run"], d.trace)
        expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "nothing reported \(f.handled) \(f.warnings)")
        return p
    }

    // 10c. Syntax errors raised while code runs (parser and compiler phase) pause; at the top level they do not.
    debuggerCheck("10c run-time syntax errors from the parser and the compiler pause once; top-level ones do not") {
        let f = DebugFixture("NSObject subclass: DbgSyn [ load: text [ ^ sys evaluate: text ] ]")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        var p: [String] = []
        let r1 = f.run("DbgSyn new load: '3 +'")
        let r2 = f.run("DbgSyn new load: '[:x | x := 1]'")
        expect(&p, r1.hasPrefix("error SyntaxError") && r2.contains("cannot assign to argument"), "results \(r1) / \(r2)")
        expect(&p, d.records.count == 2, "pauses \(d.trace)")
        let r3 = f.run("[:y | y := 2]")
        expect(&p, r3.contains("cannot assign to argument") && d.records.count == 2, "top level: \(r3), \(d.records.count) pauses")
        expect(&p, f.run("[DbgSyn new load: '[:x | x := 1]'] on: SyntaxError do: [:e | 0]") == "0" && d.records.count == 2, "handled")
        return p
    }

    // 11. Suppression.
    debuggerCheck("11 suppressed: printString with a failing description, respondsTo:, at:ifAbsent:, withoutDebugger") {
        let f = DebugFixture("NSObject subclass: DbgDesc [ description [ ^ nil descBoom ] ]")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        var p: [String] = []
        let r1 = f.run("DbgDesc new printString")
        let r2 = f.run("(DbgDesc new respondsTo: #foo) | (#(1) at: 5 ifAbsent: [false]) | ((#{} at: #k ifAbsent: [false]))")
        let r3 = f.run("#(1 2) detect: [:x | x > 5] ifNone: [0]")
        let r4 = (try? f.I.withoutDebugger { try f.I.evaluate("1/0") }) == nil
        expect(&p, r1 == "'a DbgDesc'", "printString \(r1)")
        expect(&p, r2 == "false" && r3 == "0" && r4, "\(r2) \(r3) \(r4)")
        expect(&p, d.records.isEmpty, "no pause: \(d.trace)")
        return p
    }

    // 12. Nested pauses and the environment while paused.
    debuggerCheck("12 while paused: nested pauses, callbacks do not become the pending unwind") {
        let f = DebugFixture("""
        Smalltalk at: #DbgOk put: false.
        NSObject subclass: DbgNest [
            run [ | r | r := 0. #(1) enumerateObjectsUsingBlock: [:o :i :s | DbgOk ifFalse: [1/0]. r := 5]. ^ r ]
            cb [ ^ nil cbBoom ]
        ]
        """)
        var p: [String] = []
        var nested = ""
        let d = ScriptedDebugger(f.I) { pz, _ in
            if pz.level == 1 {
                // An evaluation while paused fails: nested pause (proceeded), the outer computation is intact.
                do { _ = try f.I.evaluate("nil nestedBoom") } catch let e as STError { nested = e.fullDescription } catch {}
                // A callback error while paused goes to the error handler, not to the paused foreign call.
                f.I.callbackSend(try? f.I.evaluate("DbgNest new"), "cb", [])
                expect(&p, !f.I.isUnwindPending, "no pending unwind while paused")
                _ = try? f.I.evaluate("Smalltalk at: #DbgOk put: true")
                return .restart(pz.frames.first { $0.name == "DbgNest>>run" }!)
            }
            return .proceed
        }
        let r = f.run("DbgNest new run")
        expect(&p, r == "5", "outer result after restart \(r)")
        expect(&p, d.records.map { $0.level } == [1, 2, 2], "levels \(d.trace)")
        expect(&p, nested.hasPrefix("MessageNotUnderstood: nil does not understand #nestedBoom"), "nested error \(nested)")
        expect(&p, f.handled.count == 1 && f.handled[0].hasPrefix("MessageNotUnderstood: nil does not understand #cbBoom"), "callback report \(f.handled)")
        expect(&p, d.records.count == 3 && d.records[1].frames == ["doIt"], "nested pause has only its own frames \(d.trace)")
        // Pausing is refused beyond the nesting limit and when the host says so.
        d.cannotPause = "a modal window is open"
        f.transcript = ""
        expect(&p, f.run("1/0").hasPrefix("error ZeroDivide") && d.records.count == 3, "refused pause proceeds")
        expect(&p, f.transcript == "(debugger not opened: a modal window is open)\n", "one line: '\(f.transcript)'")
        return p
    }

    // 13. Evaluation in a frame and assignment.
    debuggerCheck("13 evaluate in a frame: variables, self, instance variables, assignment") {
        let f = DebugFixture("""
        NSObject subclass: DbgCtx [
            | count |
            calc: n [ | t | t := n + 1. count := 5. self halt. ^ t * count ]
            blk: n [ ^ #(1) collect: [:e | | w | w := e + n. self halt. w] ]
            err: n [ | t | t := n. ^ t / 0 ]
        ]
        """)
        var p: [String] = []
        var evals: [String] = []
        func ev(_ fr: STDebugFrame, _ s: String) -> String {
            do { return f.I.printString(try fr.evaluate(s)) } catch let e as STError { return "error " + e.fullDescription } catch { return "error" }
        }
        var phase = 0
        let d = ScriptedDebugger(f.I) { pz, _ in
            let fr = pz.frames[0]
            switch phase {
            case 0:
                evals = [ev(fr, "t"), ev(fr, "self class name"), ev(fr, "count"), ev(fr, "n + t + count"), ev(fr, "t := 100"), ev(fr, "^ 1"), ev(fr, "zork := 3. zork + 1")]
                try? fr.setVariable("count", makeNumber(2))
                return .resume
            case 1:
                evals = [ev(fr, "w"), ev(fr, "n"), ev(fr, "e"), ev(fr, "n := 40")]
                return .resume
            case 2:
                return .returnValue(fr, try? fr.evaluate("t * 3"))
            default:
                _ = ev(fr, "t := 7")
                return .stepOver
            }
        }
        let r = f.run("DbgCtx new calc: 4")
        expect(&p, r == "200", "assignment visible after resume: \(r)")
        expect(&p, evals.count == 7 && evals[0] == "5" && evals[1] == "'DbgCtx'" && evals[2] == "5" && evals[3] == "14" && evals[4] == "100", "evals \(evals)")
        expect(&p, evals.count == 7 && evals[5].contains("^ cannot be used"), "^ rejected: \(evals.count == 7 ? evals[5] : "")")
        expect(&p, evals.count == 7 && evals[6] == "4" && f.run("zork") == "3", "free names are workspace variables")
        phase = 1
        let r2 = f.run("DbgCtx new blk: 2")
        expect(&p, evals == ["3", "2", "1", "40"] && r2 == "#(3)", "block frame: \(evals) \(r2)")
        phase = 2
        let r3 = f.run("DbgCtx new err: 6")
        expect(&p, r3 == "18", "returnValue of an evaluated expression: \(r3)")
        phase = 3
        let r4 = f.run("DbgCtx new calc: 1")
        expect(&p, r4 == "35", "assignment then step: \(r4) \(d.records.last?.description ?? "")")
        expect(&p, d.records.last?.vars.contains("t=7") == true, "step sees the assigned value")
        return p
    }

    // 14. Golden files give identical results with a debugger that always proceeds (in a child process:
    // class definitions are process-wide, so the files cannot run twice in one process).
    debuggerCheck("14 golden files are unchanged with a debugger that always proceeds") {
        let proc = Process()
        proc.executableURL = Bundle.main.executableURL
        proc.arguments = ["--debugger-golden"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        if proc.terminationStatus == 0, let last = text.split(separator: "\n").last { perfNumbers.append("debugger golden: " + last) }
        return proc.terminationStatus == 0 ? [] : [text]
    }

    // 15. Performance with a debugger attached (not stepping).
    debuggerCheck("15 performance: 1M-iteration loop with and without a debugger attached") {
        let src = "| s | s := 0. 1 to: 1000000 do: [:i | s := s + i]. s"
        func measure(_ attach: Bool) throws -> Double {
            let I = STInterpreter()
            let d = attach ? ScriptedDebugger(I) { _, _ in .proceed } : nil
            let code = try I.compile(src, name: "perf")
            let ms = try milliseconds { for s in code.statements { _ = try I.run(s) } }
            withExtendedLifetime(d) {}
            return ms
        }
        let plain = try (0..<3).map { _ in try measure(false) }.min()!
        let attached = try (0..<3).map { _ in try measure(true) }.min()!
        let line = String(format: "1M loop: %.0f ms without, %.0f ms with a debugger attached", plain, attached)
        perfNumbers.append("debugger perf: " + line)
        return attached < plain * 1.15 + 20 ? [] : [line]
    }
}

func makeNumber(_ i: Int) -> AnyObject { NSNumber(value: i) }

/// `stalk-test --debugger-golden`: runs the golden files with a debugger that always proceeds; exits 0 if unchanged.
func runDebuggerGoldenMode() -> Never {
    var problems: [String] = []
    var pauses = 0
    for file in files {
        let path = (goldenDir as NSString).appendingPathComponent(file)
        let holder = STInterpreter()
        let d = ScriptedDebugger(holder) { _, _ in pauses += 1; return .proceed }
        d.limit = .max
        switch goldenProblems(path, debugger: d) {
        case .failure(let w): problems.append("\(file): \(w.why)")
        case .success(let (p, _)): if !p.isEmpty { problems.append("\(file):\n" + p.joined(separator: "\n")) }
        }
    }
    if problems.isEmpty {
        out("\(files.count) files identical with an always-proceed debugger (\(pauses) pauses)")
        exit(0)
    }
    out(problems.joined(separator: "\n"))
    exit(1)
}
