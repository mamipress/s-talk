import Foundation
@testable import STalkCore
import STShim

// Independent audit of the debugger core (STAGE6-DEBUGGER-DESIGN 7.1 and beyond). Written by the tester, not the
// implementer. Tests named "audit …" that fail demonstrate bugs; they are left failing on purpose.

func auditCheck(_ name: String, _ body: () throws -> [String]) {
    runnerCheck("audit " + name) {
        let p = try body()
        return (p.isEmpty, p.joined(separator: "\n"))
    }
}

/// Interpreter state that must be back to rest after a top-level evaluation or callback finished.
func auditState(_ I: STInterpreter, strict: Bool = true) -> [String] {
    var p: [String] = []
    if I.current != nil { p.append("current is not nil") }
    if I.depth != 0 { p.append("depth \(I.depth)") }
    if I.foreignDepth != 0 { p.append("foreignDepth \(I.foreignDepth)") }
    if st_foreign_depth() != 0 { p.append("shim foreign depth \(st_foreign_depth())") }
    if I.pendingUnwind != nil { p.append("pendingUnwind \(I.pendingUnwind!)") }
    if !I.handlerStack.isEmpty { p.append("handlerStack has \(I.handlerStack.count) entries") }
    if I.debug.suppress != 0 { p.append("suppress \(I.debug.suppress)") }
    if I.debug.stepMode != nil { p.append("stepMode \(I.debug.stepMode!)") }
    if I.debug.deferredUnwind != nil { p.append("deferredUnwind \(I.debug.deferredUnwind!)") }
    if I.debugStepping { p.append("debugStepping is true") }
    if I.pauseDepth != 0 { p.append("pauseDepth \(I.pauseDepth)") }
    if I.debug.depthBase != 0 { p.append("depthBase \(I.debug.depthBase)") }
    if strict, I.debug.unwindIssued { p.append("unwindIssued still true") }
    return p
}

/// Behavioural health check: evaluation, an unhandled error pausing once, deep recursion, a Cocoa callback.
func auditHealthy(_ f: DebugFixture, _ d: ScriptedDebugger, _ label: String) -> [String] {
    var p: [String] = []
    let savedAnswer = d.answer
    d.answer = { _, _ in .proceed }
    defer { d.answer = savedAnswer }
    var n = d.records.count
    let v = f.r("3 + 4")
    if v != "7" || d.records.count != n { p.append("\(label): '3 + 4' gave \(v) with \(d.records.count - n) pause(s): \(d.records.dropFirst(n).map { $0.description })") }
    n = d.records.count
    let e = f.r("1/0")
    if !e.hasPrefix("error ZeroDivide") || d.records.count != n + 1 { p.append("\(label): '1/0' gave \(e) with \(d.records.count - n) pause(s)") }
    n = d.records.count
    let c = f.r("| s | s := 0. #(1 2 3) enumerateObjectsUsingBlock: [:o :i :stop | s := s + o]. s")
    if c != "6" || d.records.count != n { p.append("\(label): callback sum gave \(c)") }
    _ = f.r("NSObject subclass: AuditDeep [ down: n [ ^ n = 0 ifTrue: [0] ifFalse: [1 + (self down: n - 1)] ] ]")
    let deep = f.r("AuditDeep new down: \(f.I.maxDepth - 10)")
    if deep != "\(f.I.maxDepth - 10)" { p.append("\(label): deep recursion gave \(deep.prefix(80))") }
    p += auditState(f.I, strict: false).map { "\(label): " + $0 }
    return p
}

func auditFrames(_ r: ScriptedDebugger.Record) -> String { U("\(r.frames[0]):\(r.snippet)") }

// Classes are registered process-wide (ObjC runtime), so every fixture gets its own class names: the test sources
// write the prefix "Au", which is replaced by a unique tag (T) and removed again from results (U).
var auTag = "Au"
var auCount = 0
func T(_ s: String) -> String { s.replacingOccurrences(of: "Au", with: auTag) }
func U(_ s: String) -> String { s.replacingOccurrences(of: auTag, with: "Au") }
struct AuditSetupFailed: Error, CustomStringConvertible { let description: String }

/// A fresh interpreter with uniquely named classes; a setup that does not compile or run fails the test.
func newFix(_ setup: String) throws -> DebugFixture {
    auCount += 1
    auTag = "Au\(auCount)q"
    let f = DebugFixture()
    if !setup.isEmpty {
        do { _ = try f.I.evaluate(T(setup), name: "setup") } catch let e as STError { throw AuditSetupFailed(description: "setup failed: " + e.fullDescription) }
    }
    return f
}

extension DebugFixture {
    /// `run` with the class-name tag applied to the source and removed from the result.
    func r(_ src: String) -> String { U(run(T(src))) }
    func object(_ src: String) throws -> AnyObject? { try I.evaluate(T(src)) }
}

extension STPause {
    func frame(_ name: String) -> STDebugFrame? { frames.first { U($0.name) == name } }
    var names: [String] { frames.map { U($0.name) } }
}

func runDebuggerAudit() {
    if ProcessInfo.processInfo.environment["STALK_AUDIT_GOLDEN"] == "1" { runAuditGoldenMode() }
    auditHandlers()
    auditCommands()
    auditStepping()
    auditFramesAndEval()
    auditRobustness()
    auditMore()
    auditExamples()
    auditRound2()
    auditPerformance()
}

// MARK: - handler stack

func auditHandlers() {
    // Every program gives the same result with an always-proceed debugger as without one, and pauses exactly
    // when no on:do: catches the error (design 4.2-3).
    auditCheck("H1 handler stack: pause count and same result as without a debugger") {
        let setup = """
        Exception subclass: AuNote [ ]. Error subclass: AuErr [ ]. AuErr subclass: AuSubErr [ ].
        NSObject subclass: AuH [
            boom [ ^ 1 / 0 ]
            guarded [ ^ [self boom] on: ZeroDivide do: [:e | e return: -1] ]
            passing [ ^ [self boom] on: ZeroDivide do: [:e | e pass] ]
            compare: other [ ^ nil zork ]
        ]
        log := NSMutableArray new. n := 0
        """
        let cases: [(String, Int)] = [
            ("[[1/0] on: ZeroDivide do: [:e | e signal]] on: ZeroDivide do: [:e | 7]", 0),
            ("[[1/0] on: ZeroDivide do: [:e | e signal: 'again']] on: Error do: [:e | e messageText]", 0),
            ("[[nil foo] on: ZeroDivide do: [:e | 1]] on: MessageNotUnderstood do: [:e | 2]", 0),
            ("[[1/0] on: ZeroDivide do: [:e | nil bar]] on: MessageNotUnderstood do: [:e | 3]", 0),
            ("[[1/0] on: ZeroDivide do: [:e | nil bar]] on: ZeroDivide do: [:e | 3]", 1),
            ("[1/0] on: ZeroDivide do: [:e | 2/0]", 1),
            ("[[1/0] on: ZeroDivide do: [:e | 2/0]] on: ZeroDivide do: [:e | 4]", 0),
            ("[[10] ensure: [1/0]] on: ZeroDivide do: [:e | 4]", 0),
            ("[10] ensure: [1/0]", 1),
            ("[[1/0] ensure: [2/0]] on: ZeroDivide do: [:e | 6]", 0),
            ("[[1/0] ifCurtailed: [log add: #c]] on: ZeroDivide do: [:e | 5]", 0),
            ("[[1/0] ifCurtailed: [nil foo]] on: ZeroDivide do: [:e | 5]", 1),
            ("[nil foo] on: Exception do: [:e | 8]", 0),
            ("[AuNote signal: 'n'] on: Error do: [:e | 1]", 1),
            ("[AuNote signal: 'n'] on: Exception do: [:e | e messageText]", 0),
            ("[AuNote new signal] on: AuNote do: [:e | 9]", 0),
            ("[AuSubErr signal: 's'] on: AuErr do: [:e | e messageText]", 0),
            ("[AuErr signal: 's'] on: AuSubErr do: [:e | e messageText]", 1),
            ("[AuErr signal: 's'] on: ZeroDivide, AuSubErr, AuErr do: [:e | 10]", 0),
            ("[AuErr signal: 's'] on: ZeroDivide, AuSubErr, MessageNotUnderstood do: [:e | 10]", 1),
            ("[[[1/0] on: MessageNotUnderstood do: [:e | 1]] on: AuErr do: [:e | 2]] on: ZeroDivide do: [:e | 3]", 0),
            ("[[[1/0] on: ZeroDivide do: [:e | e outer]] on: MessageNotUnderstood do: [:e | 2]] on: ZeroDivide do: [:e | 3]", 0),
            ("[[[1/0] on: ZeroDivide do: [:e | e pass]] on: ZeroDivide do: [:e | e pass]] on: MessageNotUnderstood do: [:e | 3]", 1),
            ("[[[1/0] on: ZeroDivide do: [:e | e pass]] on: ZeroDivide do: [:e | e signal]] on: MessageNotUnderstood do: [:e | 3]", 1),
            ("n := 0. [n := n + 1. n < 4 ifTrue: [nil foo]. n] on: MessageNotUnderstood do: [:e | e retry]", 0),
            ("n := 0. [[n := n + 1. n < 3 ifTrue: [1/0]. n = 3 ifTrue: [nil foo]. n] on: ZeroDivide do: [:e | e retry]] on: MessageNotUnderstood do: [:e | -9]", 0),
            ("n := 0. [n := n + 1. n < 3 ifTrue: [1/0]. nil foo] on: ZeroDivide do: [:e | e retry]", 1),
            ("AuH new guarded", 0),
            ("AuH new passing", 1),
            ("[AuH new passing] on: ZeroDivide do: [:e | 11]", 0),
            ("[AuH new performSelector: #boom] on: ZeroDivide do: [:e | 12]", 0),
            ("AuH new performSelector: #boom", 1),
            ("[(NSArray arrayWithObject: AuH new) , (NSArray arrayWithObject: AuH new)] value size", 0),
            ("[(((NSArray arrayWithObject: AuH new) arrayByAddingObject: AuH new) sortedArrayUsingSelector: #compare:) count] on: MessageNotUnderstood do: [:e | 13]", 0),
            ("(((NSArray arrayWithObject: AuH new) arrayByAddingObject: AuH new) sortedArrayUsingSelector: #compare:) count", 1),
            ("[#(1 2) enumerateObjectsUsingBlock: [:o :i :s | [nil foo] on: ZeroDivide do: [:e | 0]]] on: MessageNotUnderstood do: [:e | 14]", 0),
            ("#(1 2) enumerateObjectsUsingBlock: [:o :i :s | [nil foo] on: ZeroDivide do: [:e | 0]]", 1),
            ("#(1 2) do: [:x | [x / 0] on: ZeroDivide do: [:e | e return: 0]]. 15", 0),
            ("[#(3 1 2) sorted: [:a :b | a foo]] on: Error do: [:e | 16]", 0),
            ("[#(1 2) collect: [:x | x / 0]] on: ZeroDivide do: [:e | e return: 17]", 0),
            ("[#(1 2) inject: 0 into: [:a :x | a zork]] on: MessageNotUnderstood do: [:e | 18]", 0),
            ("#(1 2) detect: [:x | x > 5] ifNone: [nil]", 0),
            ("[Error new signal: 'x'] on: Error do: [:e | e messageText]", 0),
            ("[Error signal] on: Error do: [:e | e return]", 0),
            ("| e2 | e2 := [1/0] on: ZeroDivide do: [:e | e]. [e2 signal] on: ZeroDivide do: [:e | 19]", 0),
            ("| e2 | e2 := [1/0] on: ZeroDivide do: [:e | e]. e2 signal", 1),
            ("| e2 | e2 := [1/0] on: ZeroDivide do: [:e | e]. e2 pass", 1),
            ("[[1/0] on: ZeroDivide do: [:e | e retry: 3]] on: Error do: [:e | 20]", 0),
            ("[:x | x] value", 1),
            ("[^ 3] on: Error do: [:e | 21]", 0),
            ("[[1/0] ensure: [log add: #e1]] on: ZeroDivide do: [:e | log add: #h. 22]", 0),
        ]
        let plain = try newFix(setup)
        let plainTag = auTag
        let dbg = try newFix(setup)
        let dbgTag = auTag
        defer { auTag = dbgTag }
        let d = ScriptedDebugger(dbg.I) { _, _ in .proceed }
        d.limit = 100000
        var p: [String] = []
        for (src, want) in cases {
            let before = d.records.count
            auTag = plainTag
            let a = plain.r(src)
            auTag = dbgTag
            let b = dbg.r(src)
            let got = d.records.count - before
            expect(&p, a == b, "\(src)\n   plain: \(a)\n   debug: \(b)")
            expect(&p, got == want, "\(src)\n   \(got) pause(s), expected \(want) (result \(b)) \(d.records.dropFirst(before).map { $0.summary })")
            p += auditState(dbg.I).map { "\(src): " + $0 }
            p += auditState(plain.I).map { "plain \(src): " + $0 }
        }
        auTag = plainTag
        let plainLog = plain.r("log")
        auTag = dbgTag
        expect(&p, plainLog == dbg.r("log"), "ensure / curtail logs differ: \(plainLog) vs \(dbg.r("log"))")
        expect(&p, plain.handled == dbg.handled, "error handler reports differ: \(plain.handled) vs \(dbg.handled)")
        return p
    }

    // Handlers of a paused evaluation do not apply to evaluations made while paused (4.3-2).
    auditCheck("H2 handlers of the paused evaluation do not hide errors of evaluations made while paused") {
        let f = try newFix("")
        var inner = ""
        var innerPauses = 0
        let d = ScriptedDebugger(f.I) { p, _ in
            if p.level == 1 {
                inner = f.r("1/0")
                return .resume
            }
            innerPauses += 1
            return .proceed
        }
        let r = f.r("[self halt. 5] on: ZeroDivide do: [:e | -1]")
        var p: [String] = []
        expect(&p, r == "5" && inner.hasPrefix("error ZeroDivide") && innerPauses == 1, "result \(r), inner \(inner), inner pauses \(innerPauses)\n\(d.trace)")
        p += auditHealthy(f, d, "after")
        return p
    }

    // Unwinding by debugger commands through on:do: / ensure: frames leaves no handler behind.
    auditCheck("H3 restart / return / terminate through on:do: frames: handler stack is clean, ensure: runs once") {
        let setup = """
        NSObject subclass: AuU [
            | log |
            init [ log := NSMutableArray new ]
            log [ ^ log ]
            top: k [ ^ [[self mid: k] ensure: [log add: #topEnsure]] on: MessageNotUnderstood do: [:e | -1] ]
            mid: k [ ^ [[self low: k] ifCurtailed: [log add: #midCurtailed]] on: KeyNotFound do: [:e | -2] ]
            low: k [ ^ [k / 0] ensure: [log add: #lowEnsure] ]
        ]
        u := AuU new
        """
        var p: [String] = []
        for mode in ["restart-top", "return-mid", "return-top", "terminate", "restart-doit"] {
            let f = try newFix(setup)
            var first = true
            let d = ScriptedDebugger(f.I) { pz, _ in
                guard first else { return .proceed }
                first = false
                func frame(_ n: String) -> STDebugFrame { pz.frame(n) ?? pz.frames[0] }
                switch mode {
                case "restart-top":
                    _ = f.r("AuU extend [ low: k [ ^ [k * 2] ensure: [log add: #lowEnsure2] ] ]")
                    return .restart(frame("AuU>>top:"))
                case "return-mid": return .returnValue(frame("AuU>>mid:"), makeNumber(40))
                case "return-top": return .returnValue(frame("AuU>>top:"), "str" as NSString)
                case "restart-doit":
                    _ = f.r("AuU extend [ low: k [ ^ k + 100 ] ]")
                    return .restart(pz.frames.last!)
                default: return .terminate
                }
            }
            let r = f.r("(u top: 21) printString , '!'")
            let log = f.r("u log")
            let want: [String: (String, String)] = [
                "restart-top": ("'42!'", "#(#lowEnsure #midCurtailed #topEnsure #lowEnsure2 #topEnsure)"),
                "return-mid": ("'40!'", "#(#lowEnsure #midCurtailed #topEnsure)"),
                "return-top": ("'''str''!'", "#(#lowEnsure #midCurtailed #topEnsure)"),
                "terminate": ("terminated", "#(#lowEnsure #midCurtailed #topEnsure)"),
                "restart-doit": ("'121!'", "#(#lowEnsure #midCurtailed #topEnsure #topEnsure)"),
            ]
            expect(&p, r == want[mode]!.0, "\(mode): result \(r), expected \(want[mode]!.0)")
            expect(&p, log == want[mode]!.1, "\(mode): log \(log), expected \(want[mode]!.1)")
            expect(&p, d.records.count == 1, "\(mode): pauses \(d.trace)")
            p += auditState(f.I).map { "\(mode): " + $0 }
            p += auditHealthy(f, d, mode)
            expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "\(mode): reports \(f.handled) \(f.warnings)")
        }
        return p
    }
}

// MARK: - restart / return / terminate

func auditCommands() {
    auditCheck("C1 restart after the method was removed, after its temporaries changed, repeated restarts") {
        var p: [String] = []
        // Removed method: the old definition runs again (design 4.4).
        let f = try newFix("Smalltalk at: #AuTries put: 0. NSObject subclass: AuC [ a [ ^ self b + 1 ] b [ Smalltalk at: #AuTries put: AuTries + 1. ^ AuTries < 3 ifTrue: [nil zork] ifFalse: [AuTries] ] ]")
        var removed = ""
        let d = ScriptedDebugger(f.I) { pz, i in
            if i == 0 { removed = f.r("NSObject subclass: AuC [ a [ ^ self b + 1 ] ]. AuC new respondsTo: #b") }
            return .restart(pz.frames[0])
        }
        let r = f.r("AuC new a")
        expect(&p, r == "4" && d.records.count == 2, "removed method: result \(r) (respondsTo: #b after removing gave \(removed))\n\(d.trace)")
        p += auditHealthy(f, d, "removed")
        // Different number of temporaries and statements in the new definition.
        let g = try newFix("NSObject subclass: AuC2 [ calc: n [ | a | a := n. ^ a zork ] ]")
        let d2 = ScriptedDebugger(g.I) { pz, _ in
            _ = g.r("NSObject subclass: AuC2 [ calc: n [ | a b c d | a := n. b := a * 2. c := b + 1. d := [:x | x + c] value: 1. ^ d ] ]")
            return .restart(pz.frames[0])
        }
        let r2 = g.r("AuC2 new calc: 5")
        expect(&p, r2 == "12" && d2.records.count == 1, "more temporaries: \(r2)\n\(d2.trace)")
        // Fewer temporaries.
        let h = try newFix("NSObject subclass: AuC3 [ calc: n [ | a b c | a := n. b := a. c := b. ^ c zork ] ]")
        let d3 = ScriptedDebugger(h.I) { pz, _ in
            _ = h.r("NSObject subclass: AuC3 [ calc: n [ ^ n ] ]")
            return .restart(pz.frames[0])
        }
        let r3 = h.r("AuC3 new calc: 5")
        expect(&p, r3 == "5" && d3.records.count == 1, "fewer temporaries: \(r3)")
        p += auditHealthy(h, d3, "temps")
        return p
    }

    auditCheck("C2 restart several levels up, restart of block and doIt frames, return with another type") {
        var p: [String] = []
        let f = try newFix("""
        Smalltalk at: #AuCalls put: NSMutableArray new. Smalltalk at: #AuFail put: true.
        NSObject subclass: AuL [
            l1: a [ AuCalls add: #l1. ^ (self l2: a + 1) , '-1' ]
            l2: a [ AuCalls add: #l2. ^ (self l3: a + 1) , '-2' ]
            l3: a [ AuCalls add: #l3. ^ (self l4: a + 1) , '-3' ]
            l4: a [ AuCalls add: #l4. ^ AuFail ifTrue: [Smalltalk at: #AuFail put: false. a zork] ifFalse: [a printString] ]
        ]
        """)
        var pick = "AuL>>l1:"
        var ret: AnyObject?? = nil
        let d = ScriptedDebugger(f.I) { pz, _ in
            guard let fr = pz.frame(pick) else { return .proceed }
            if let v = ret { return .returnValue(fr, v) }
            return .restart(fr)
        }
        let r = f.r("(AuL new l1: 1) , '!'")
        expect(&p, r == "'4-3-2-1!'", "restart l1: \(r)")
        expect(&p, f.r("AuCalls") == "#(#l1 #l2 #l3 #l4 #l1 #l2 #l3 #l4)", "calls \(f.r("AuCalls"))")
        _ = f.r("AuCalls removeAllObjects. Smalltalk at: #AuFail put: true")
        pick = "AuL>>l3:"; ret = .some("X" as NSString)
        let r2 = f.r("(AuL new l1: 1) , '!'")
        expect(&p, r2 == "'X-2-1!'", "return from l3: \(r2)")
        // Return nil from l2: the caller's `nil , '-1'` fails -> a second pause (in l1), answered by returning nil from l1
        // -> a third pause in the doIt, which answers nil.
        _ = f.r("Smalltalk at: #AuFail put: true")
        var seq: [String] = []
        d.answer = { pz, _ in
            seq.append(pz.names[0])
            if seq.count == 1, let fr = pz.frame("AuL>>l2:") { return .returnValue(fr, nil) }
            return .returnValue(pz.frames[0], nil)
        }
        let r3 = f.r("(AuL new l1: 1) , '!'")
        expect(&p, seq == ["AuL>>l4:", "AuL>>l1:", "doIt"] && r3 == "nil", "returning nil into ', ': pauses in \(seq), result \(r3)")
        p += auditHealthy(f, d, "levels")

        // Block frame called by a primitive: restart keeps the element, return gives the block's value.
        let g = try newFix("seen := NSMutableArray new. bad := true")
        var mode = "restart"
        let d2 = ScriptedDebugger(g.I) { pz, _ in
            expectBlock: do {
                guard pz.frames[0].isBlock else { break expectBlock }
                return mode == "restart" ? .restart(pz.frames[0]) : .returnValue(pz.frames[0], makeNumber(-5))
            }
            return .terminate
        }
        let r4 = g.r("#(1 2 3) collect: [:x | seen add: x. (x = 2 and: [bad]) ifTrue: [bad := false. nil zork]. x * 10]")
        expect(&p, r4 == "#(10 20 30)" && g.r("seen") == "#(1 2 2 3)", "block restart in collect: \(r4) seen \(g.r("seen"))")
        mode = "return"
        _ = g.r("bad := true")
        let r5 = g.r("#(1 2 3) collect: [:x | (x = 2 and: [bad]) ifTrue: [bad := false. nil zork]. x * 10]")
        expect(&p, r5 == "#(10 -5 30)", "block return in collect: \(r5)")
        _ = g.r("bad := true")
        let r6 = g.r("#(1 2 3) inject: 0 into: [:a :x | (x = 2 and: [bad]) ifTrue: [bad := false. nil zork]. a + x]")
        expect(&p, r6 == "-2", "block return in inject:into: \(r6)")
        p += auditHealthy(g, d2, "blocks")
        return p
    }

    auditCheck("C3 commands across one and two foreign boundaries: ensure: runs once, state is clean") {
        let setup = """
        NSObject subclass: AuF [
            | log fail |
            init [ log := NSMutableArray new. fail := true ]
            log [ ^ log ]
            arm [ fail := true ]
            leaf: x [ log add: #leaf. ^ fail ifTrue: [fail := false. x zork] ifFalse: [x * 2] ]
            viaBlock: arr [ | s | s := 0. log add: #viaBlock.
                [arr enumerateObjectsUsingBlock: [:o :i :stop | s := s + (self leaf: o)]] ensure: [log add: #ensBlock].
                ^ s ]
            perform [ log add: #perform. ^ [self performSelector: #leafNine] ensure: [log add: #ensPerform] ]
            leafNine [ ^ self leaf: 9 ]
            twoLevels: arr [ | s | s := 0. log add: #two.
                [arr enumerateObjectsUsingBlock: [:o :i :stop | s := s + (self performSelector: #leafNine)]] ensure: [log add: #ensTwo].
                ^ s ]
            compare: other [ ^ fail ifTrue: [fail := false. nil zork] ifFalse: [0] ]
            sort [ log add: #sort. ^ [((NSArray arrayWithObject: self) arrayByAddingObject: self) sortedArrayUsingSelector: #compare:] ensure: [log add: #ensSort] ]
            someKey [ log add: #kvc. ^ self leaf: 4 ]
            kvc [ ^ [self valueForKey: 'someKey'] ensure: [log add: #ensKvc] ]
        ]
        f := AuF new
        """
        struct Case { let src: String; let frame: String; let cmd: String; let result: String; let log: String }
        let cases: [Case] = [
            Case(src: "f viaBlock: #(1 2 3)", frame: "AuF>>viaBlock:", cmd: "restart", result: "12", log: "#(#viaBlock #leaf #ensBlock #viaBlock #leaf #leaf #leaf #ensBlock)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "AuF>>viaBlock:", cmd: "return", result: "77", log: "#(#viaBlock #leaf #ensBlock)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "", cmd: "terminate", result: "terminated", log: "#(#viaBlock #leaf #ensBlock)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "[] in [] in AuF>>viaBlock:", cmd: "return", result: "10", log: "#(#viaBlock #leaf #leaf #leaf #ensBlock)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "[] in [] in AuF>>viaBlock:", cmd: "restart", result: "12", log: "#(#viaBlock #leaf #leaf #leaf #leaf #ensBlock)"),
            Case(src: "f twoLevels: #(1 2)", frame: "[] in [] in AuF>>twoLevels:", cmd: "restart", result: "36", log: "#(#two #leaf #leaf #leaf #ensTwo)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "AuF>>leaf:", cmd: "restart", result: "12", log: "#(#viaBlock #leaf #leaf #leaf #leaf #ensBlock)"),
            Case(src: "f viaBlock: #(1 2 3)", frame: "doIt", cmd: "restart", result: "12", log: "#(#viaBlock #leaf #ensBlock #viaBlock #leaf #leaf #leaf #ensBlock)"),
            Case(src: "f perform", frame: "AuF>>perform", cmd: "restart", result: "18", log: "#(#perform #leaf #ensPerform #perform #leaf #ensPerform)"),
            Case(src: "f perform", frame: "AuF>>perform", cmd: "return", result: "77", log: "#(#perform #leaf #ensPerform)"),
            Case(src: "f perform", frame: "AuF>>leafNine", cmd: "return", result: "77", log: "#(#perform #leaf #ensPerform)"),
            Case(src: "f perform", frame: "", cmd: "terminate", result: "terminated", log: "#(#perform #leaf #ensPerform)"),
            Case(src: "f twoLevels: #(1 2)", frame: "AuF>>twoLevels:", cmd: "restart", result: "36", log: "#(#two #leaf #ensTwo #two #leaf #leaf #ensTwo)"),
            Case(src: "f twoLevels: #(1 2)", frame: "AuF>>twoLevels:", cmd: "return", result: "77", log: "#(#two #leaf #ensTwo)"),
            Case(src: "f twoLevels: #(1 2)", frame: "[] in AuF>>twoLevels:", cmd: "restart", result: "36", log: "#(#two #leaf #leaf #leaf #ensTwo)"),
            Case(src: "f twoLevels: #(1 2)", frame: "AuF>>leafNine", cmd: "restart", result: "36", log: "#(#two #leaf #leaf #leaf #ensTwo)"),
            Case(src: "f twoLevels: #(1 2)", frame: "", cmd: "terminate", result: "terminated", log: "#(#two #leaf #ensTwo)"),
            Case(src: "f twoLevels: #(1 2)", frame: "doIt", cmd: "return", result: "77", log: "#(#two #leaf #ensTwo)"),
            Case(src: "f sort count", frame: "AuF>>sort", cmd: "restart", result: "2", log: "#(#sort #ensSort #sort #ensSort)"),
            Case(src: "f sort", frame: "AuF>>sort", cmd: "return", result: "77", log: "#(#sort #ensSort)"),
            Case(src: "f sort", frame: "", cmd: "terminate", result: "terminated", log: "#(#sort #ensSort)"),
            Case(src: "f kvc", frame: "AuF>>kvc", cmd: "restart", result: "8", log: "#(#kvc #leaf #ensKvc #kvc #leaf #ensKvc)"),
            Case(src: "f kvc", frame: "AuF>>someKey", cmd: "return", result: "77", log: "#(#kvc #leaf #ensKvc)"),
            Case(src: "f kvc", frame: "", cmd: "terminate", result: "terminated", log: "#(#kvc #leaf #ensKvc)"),
        ]
        var p: [String] = []
        for c in cases {
            let f = try newFix(setup)
            var first = true
            var frames: [String] = []
            let d = ScriptedDebugger(f.I) { pz, _ in
                guard first else { return .proceed }
                first = false
                frames = pz.names
                if c.cmd == "terminate" { return .terminate }
                guard let fr = pz.frame(c.frame) else { return .proceed }
                return c.cmd == "restart" ? .restart(fr) : .returnValue(fr, makeNumber(77))
            }
            let r = f.r(c.src)
            let log = f.r("f log")
            let label = "\(c.src) / \(c.cmd) \(c.frame)"
            expect(&p, r == c.result, "\(label): result \(r), expected \(c.result) (frames \(frames))")
            expect(&p, log == c.log, "\(label): log \(log), expected \(c.log)")
            expect(&p, d.records.count == 1, "\(label): \(d.records.count) pauses: \(d.records.map { $0.summary })")
            expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "\(label): reports \(f.handled) \(f.warnings)")
            p += auditState(f.I).map { "\(label): " + $0 }
            p += auditHealthy(f, d, label)
        }
        return p
    }

    // A callback with no enclosing foreign call (a button action): commands inside it, and the state afterwards.
    auditCheck("C4 commands inside a host callback (callbackSend): state afterwards") {
        var p: [String] = []
        let setup = """
        NSObject subclass: AuB [
            | log fail |
            init [ log := NSMutableArray new. fail := true ]
            log [ ^ log ]
            action: sender [ log add: #action. [self work] ensure: [log add: #ens]. log add: #done ]
            work [ ^ fail ifTrue: [fail := false. nil zork] ifFalse: [1] ]
        ]
        b := AuB new
        """
        for cmd in ["restart-action", "return-work", "terminate", "proceed", "restart-work"] {
            let f = try newFix(setup)
            var first = true
            let d = ScriptedDebugger(f.I) { pz, _ in
                guard first else { return .proceed }
                first = false
                switch cmd {
                case "restart-action": return .restart(pz.frame("AuB>>action:") ?? pz.frames[0])
                case "restart-work": return .restart(pz.frames[0])
                case "return-work": return .returnValue(pz.frames[0], nil)
                case "terminate": return .terminate
                default: return .proceed
                }
            }
            let b = try f.object("b")
            f.I.callbackSend(b, "action:", [nil])
            let log = f.r("b log")
            let want = ["restart-action": "#(#action #ens #action #ens #done)", "return-work": "#(#action #ens #done)", "terminate": "#(#action #ens)",
                        "proceed": "#(#action #ens)", "restart-work": "#(#action #ens #done)"][cmd]!
            expect(&p, log == want, "\(cmd): log \(log), expected \(want)")
            expect(&p, f.handled.count == (cmd == "proceed" ? 1 : 0) && f.warnings.isEmpty, "\(cmd): reports \(f.handled) \(f.warnings)")
            expect(&p, d.records.count == 1, "\(cmd): pauses \(d.trace)")
            p += auditState(f.I).map { "\(cmd) (state right after the callback): " + $0 }
            p += auditHealthy(f, d, cmd)
        }
        return p
    }

    auditCheck("C5 a frame of another pause is refused; frames fail cleanly after the pause") {
        var p: [String] = []
        let f = try newFix("NSObject subclass: AuP [ go [ | v | v := 3. self halt. ^ v ] ]")
        var kept: [STDebugFrame] = []
        var nestedResult = ""
        let d = ScriptedDebugger(f.I) { pz, _ in
            if pz.level == 1 {
                kept = pz.frames
                nestedResult = f.r("nil zork")
                return .resume
            }
            // Nested pause: answering with a frame of the outer pause must not unwind the outer evaluation.
            return .restart(kept[0])
        }
        let r = f.r("AuP new go")
        expect(&p, r == "3", "outer result \(r)")
        expect(&p, nestedResult.hasPrefix("error MessageNotUnderstood"), "nested result \(nestedResult)")
        expect(&p, d.records.count == 2, d.trace)
        // After the pause: no crash, clean errors.
        guard let fr = kept.first else { return p + ["no frames"] }
        expect(&p, !fr.isValid, "frame still valid")
        do { _ = try fr.evaluate("v"); p.append("evaluate on a dead frame succeeded") } catch let e as STError {
            expect(&p, e.effectiveMessageText.contains("no longer paused"), "message \(e.effectiveMessageText)")
        }
        do { try fr.setVariable("v", nil); p.append("setVariable on a dead frame succeeded") } catch {}
        _ = fr.variables.map { f.I.printString($0.value) }
        _ = fr.range; _ = fr.line
        // A later pause must not accept a dead frame either.
        let d2 = ScriptedDebugger(f.I) { _, _ in .returnValue(fr, makeNumber(99)) }
        let r2 = f.r("AuP new go")
        expect(&p, r2 == "3", "a dead frame as the target of returnValue: \(r2)")
        p += auditHealthy(f, d2, "dead frames")
        return p
    }
}

// MARK: - stepping

func auditStepping() {
    /// Steps with `commands` (then resume) from the first halt; answers the stops as "frame:snippet".
    func stops(_ f: DebugFixture, _ src: String, _ commands: [STDebugCommand], result: inout String) -> ([String], ScriptedDebugger) {
        let d = ScriptedDebugger(f.I) { _, i in i < commands.count ? commands[i] : .resume }
        d.limit = 200
        result = f.r(src)
        return (d.records.map { auditFrames($0).replacingOccurrences(of: "\n", with: " ") }, d)
    }
    let into = STDebugCommand.stepInto, over = STDebugCommand.stepOver, out = STDebugCommand.stepOut

    auditCheck("S1 step into everything: methods, primitive blocks, inlined control flow, cascades") {
        let f = try newFix("""
        NSObject subclass: AuS [
            | acc |
            run [ | a |
                self halt.
                a := #(1 2) collect: [:x | x + 1].
                a := #(1 2) inject: 0 into: [:s :x | s + x].
                a := #(4 5) detect: [:x | x > 4] ifNone: [0].
                a > 3 ifTrue: [a := a + 1] ifFalse: [a := 0].
                [a < 8] whileTrue: [a := a + 1].
                (a > 0 and: [a < 100]) ifTrue: [a := a * 2].
                a := nil ifNil: [16].
                acc := NSMutableArray new.
                acc add: 1; add: 2.
                ^ a + self two ]
            two [ ^ 2 ]
        ]
        """)
        var r = ""
        let (got, _) = stops(f, "AuS new run", Array(repeating: into, count: 60), result: &r)
        let want = [
            "AuS>>run:halt",
            "AuS>>run:a := #(1 2) collect: [:x | x + 1]", "[] in AuS>>run:x + 1", "[] in AuS>>run:x + 1",
            "AuS>>run:a := #(1 2) inject: 0 into: [:s :x | s + x]", "[] in AuS>>run:s + x", "[] in AuS>>run:s + x",
            "AuS>>run:a := #(4 5) detect: [:x | x > 4] ifNone: [0]", "[] in AuS>>run:x > 4", "[] in AuS>>run:x > 4",
            "AuS>>run:a > 3 ifTrue: [a := a + 1] ifFalse: [a := 0]", "AuS>>run:a := a + 1",
            "AuS>>run:[a < 8] whileTrue: [a := a + 1]", "AuS>>run:a < 8", "AuS>>run:a := a + 1", "AuS>>run:a < 8", "AuS>>run:a := a + 1", "AuS>>run:a < 8",
            "AuS>>run:PAREN", "AuS>>run:a < 100", "AuS>>run:a := a * 2",
            "AuS>>run:a := nil ifNil: [16]", "AuS>>run:16",
            "AuS>>run:acc := NSMutableArray new",
            "AuS>>run:acc add: 1; add: 2",
            "AuS>>run:^ a + self two", "AuS>>two:^ 2",
        ]
        var p: [String] = []
        // The statement that starts with a parenthesis is checked separately (S1b).
        let got2 = got.map { $0.contains("and: [a < 100]) ifTrue:") ? "AuS>>run:PAREN" : $0 }
        expect(&p, got2 == want, "stops:\n   got  \(got2)\n   want \(want)")
        expect(&p, r == "18", "result \(r)")
        p += auditState(f.I)
        return p
    }

    // The range of a step pause is the statement (design 4.5: node.start ..< node.end).
    auditCheck("S1b the range of a statement that starts with a parenthesis includes the parenthesis") {
        let f = try newFix("")
        var r = ""
        let (got, _) = stops(f, "[:a | self halt. (a > 0 and: [a < 100]) ifTrue: [a * 2]. (a + 1) printString. a] value: 5", [into, into, into, into], result: &r)
        var p: [String] = []
        expect(&p, got.contains("[] in doIt:(a > 0 and: [a < 100]) ifTrue: [a * 2]") && got.contains("[] in doIt:(a + 1) printString"), "stops \(got)")
        return p
    }

    auditCheck("S2 step over / out through blocks, non-local return, and the end of the evaluation") {
        let f = try newFix("""
        NSObject subclass: AuS2 [
            find: arr [
                self halt.
                arr do: [:x |
                    x > 1 ifTrue: [^ x]].
                ^ 0 ]
            caller [ | v |
                v := self find: #(1 2 3).
                v := v + 1.
                ^ v ]
            deep [ ^ self deeper + 1 ]
            deeper [ self halt. ^ 5 ]
        ]
        """)
        var p: [String] = []
        var r = ""
        // over, over: the do: statement ends with a non-local return -> the next stop is in the caller.
        var (got, _) = stops(f, "AuS2 new caller", [over, over, over, over, over], result: &r)
        expect(&p, got == ["AuS2>>find::halt", "AuS2>>find::arr do: [:x |             x > 1 ifTrue: [^ x]]", "AuS2>>caller:v := v + 1", "AuS2>>caller:^ v"],
               "over across a non-local return: \(got)")
        expect(&p, r == "3", "result \(r)")
        p += auditState(f.I).map { "after over: " + $0 }
        // into the block, then out of it: stops in find: or its caller, not inside the block again.
        (got, _) = stops(f, "AuS2 new caller", [over, into, out], result: &r)
        expect(&p, got.count == 4 && got[2].hasPrefix("[] in AuS2>>find::") && !got[3].hasPrefix("[] in"), "into a block and out: \(got)")
        // out of the last method frame: stops in the doIt? (a doIt has one statement, already running) -> the evaluation ends.
        (got, _) = stops(f, "AuS2 new deep", [out, out, out, out], result: &r)
        expect(&p, got == ["AuS2>>deeper:halt", "AuS2>>deep:^ self deeper + 1"] || got == ["AuS2>>deeper:halt"], "out of the last frames: \(got)")
        expect(&p, r == "6", "result \(r)")
        p += auditState(f.I).map { "after out: " + $0 }
        // The step state must not leak into the next evaluation.
        let d = ScriptedDebugger(f.I) { _, _ in .stepInto }
        d.limit = 50
        _ = f.r("AuS2 new deep")
        let n = d.records.count
        let v = f.r("3 + 4. 5 + 6")
        expect(&p, v == "11" && d.records.count == n, "step into past the end leaked into the next evaluation: \(d.records.dropFirst(n).map { $0.description })")
        return p
    }

    // Design 4.5: the step state is cleared when the evaluation returns to the top level. A callback started by host
    // code (a button action) is such a top level too.
    auditCheck("S3 step state does not leak out of a host callback into a later evaluation or callback") {
        var p: [String] = []
        for cmd in ["into", "over", "out"] {
            let f = try newFix("NSObject subclass: AuS3 [ action: s [ self halt. ^ 1 ] other [ ^ 2 ] ]. o := AuS3 new")
            let d = ScriptedDebugger(f.I) { pz, _ in
                if case .halt = pz.reason { return cmd == "into" ? .stepInto : cmd == "over" ? .stepOver : .stepOut }
                return cmd == "into" ? .stepInto : cmd == "over" ? .stepOver : .stepOut
            }
            d.limit = 20
            let o = try f.object("o")
            f.I.callbackSend(o, "action:", [nil])
            let n = d.records.count
            p += auditState(f.I, strict: false).map { "\(cmd): right after the callback: " + $0 }
            d.answer = { _, _ in .resume }
            f.I.callbackSend(o, "other", [])
            expect(&p, d.records.count == n, "\(cmd): a later callback paused: \(d.records.dropFirst(n).map { $0.description })")
            let m = d.records.count
            let v = f.r("3 + 4")
            expect(&p, v == "7" && d.records.count == m, "\(cmd): a later evaluation paused: \(d.records.dropFirst(m).map { $0.description })")
        }
        return p
    }

    auditCheck("S4 errors while stepping (handled and unhandled), stepping through a foreign callback") {
        var p: [String] = []
        let f = try newFix("""
        NSObject subclass: AuS4 [
            run [ | a |
                self halt.
                a := [1/0] on: ZeroDivide do: [:e | 7].
                a := a + (self performSelector: #nine).
                #(1) enumerateObjectsUsingBlock: [:o :i :s | a := a + o].
                a zork.
                ^ a ]
            nine [ ^ 9 ]
        ]
        """)
        var r = ""
        let d = ScriptedDebugger(f.I) { pz, _ in pz.canResume ? .stepInto : .proceed }
        d.limit = 40
        r = f.r("AuS4 new run")
        let got = d.records.map { ($0.canResume ? "" : "ERROR ") + auditFrames($0) }
        let want = ["AuS4>>run:halt", "AuS4>>run:a := [1/0] on: ZeroDivide do: [:e | 7]", "[] in AuS4>>run:1/0", "[] in AuS4>>run:7",
                    "AuS4>>run:a := a + (self performSelector: #nine)", "AuS4>>nine:^ 9",
                    "AuS4>>run:#(1) enumerateObjectsUsingBlock: [:o :i :s | a := a + o]", "[] in AuS4>>run:a := a + o",
                    "AuS4>>run:a zork", "ERROR AuS4>>run:zork"]
        expect(&p, got == want, "stops:\n   got  \(got)\n   want \(want)")
        expect(&p, r.hasPrefix("error MessageNotUnderstood: 17"), "result \(r)")
        p += auditState(f.I)
        // After the error pause (proceed) the step mode is gone: the next evaluation runs free.
        let n = d.records.count
        expect(&p, f.r("3 + 4") == "7" && d.records.count == n, "stepping survived the error")
        return p
    }
}

// MARK: - frames, variables, evaluation in a frame

func auditFramesAndEval() {
    auditCheck("F1 variables: arguments, temporaries, inlined-block and outer variables, shadowing, class side, extensions") {
        var p: [String] = []
        let f = try newFix("""
        NSObject subclass: AuV [
            | count name |
            AuV class >> make: n [ | made | made := self new. made setCount: n. self halt. ^ made ]
            setCount: n [ count := n. name := 'v' ]
            walk: list with: extra [ | total |
                total := 0.
                list do: [:each | | twice |
                    twice := each * 2.
                    1 to: 2 do: [:k | | inner |
                        inner := k + twice.
                        each = 2 ifTrue: [self halt].
                        total := total + inner]].
                ^ total ]
            shadow: x [ | r | r := [:y | [:z | self halt. x + y + z] value: 3] value: 2. ^ r ]
        ]
        NSString extend [ auShout: n [ | t | t := n. self halt. ^ self uppercaseString ] ]
        NSNumber extend [ auTwice [ | t | t := self * 2. self halt. ^ t ] ]
        """)
        var vars: [[String]] = []
        var all: [[[String]]] = []
        let d = ScriptedDebugger(f.I) { pz, _ in
            vars.append(pz.frames[0].variables.map { U("\($0.name):\($0.kind)=\(f.I.printString($0.value))") })
            all.append(pz.frames.map { fr in fr.variables.map { U("\($0.name)=\(f.I.printString($0.value))") } })
            return .resume
        }
        _ = d
        expect(&p, f.r("(AuV make: 4) class name") == "'AuV'", "class side run")
        expect(&p, vars.count == 1 && vars[0].count == 3 && Array(vars[0].prefix(2)) == ["self:receiver=AuV", "n:argument=4"] && vars[0][2].hasPrefix("made:temporary=<AuV: "),
               "class-side frame variables \(vars.first ?? [])")
        vars = []; all = []
        expect(&p, f.r("AuV new walk: #(1 2) with: 9") == "18", "walk result")
        // First halt: each = 2, k = 1.
        let w0 = vars.first ?? []
        expect(&p, Array(w0.dropFirst()) == ["each:argument=2", "twice:temporary=4", "k:argument=1", "inner:temporary=5", "list:outer=#(1 2)", "extra:outer=9", "total:outer=7",
                                             "count:instanceVariable=nil", "name:instanceVariable=nil"], "block frame with inlined to:do: variables: \(w0)")
        // The method frame (index 1, below the block) shows its own variables only.
        expect(&p, all.first.map { $0.count > 1 ? Array($0[1].dropFirst()) : [] } == ["list=#(1 2)", "extra=9", "total=7", "count=nil", "name=nil"], "method frame under the block: \(all.first.map { $0.count > 1 ? $0[1] : [] } ?? [])")
        vars = []; all = []
        expect(&p, f.r("AuV new shadow: 1") == "6", "shadow result")
        expect(&p, Array((vars.first ?? []).dropFirst()) == ["z:argument=3", "y:outer=2", "x:outer=1", "r:outer=nil", "count:instanceVariable=nil", "name:instanceVariable=nil"], "nested blocks: \(vars.first ?? [])")
        vars = []; all = []
        expect(&p, f.r("'abc' auShout: 5") == "'ABC'", "extension result")
        expect(&p, vars.first == ["self:receiver='abc'", "n:argument=5", "t:temporary=5"], "extension method on NSString: \(vars.first ?? [])")
        vars = []
        expect(&p, f.r("21 auTwice") == "42", "extension on a number")
        expect(&p, vars.first == ["self:receiver=21", "t:temporary=42"], "extension method on NSNumber (tagged pointer): \(vars.first ?? [])")
        // doIt frame with workspace temporaries.
        vars = []
        expect(&p, f.r("| a b | a := 1. b := a + 1. self halt. a + b") == "3", "doIt")
        p += auditState(f.I)
        return p
    }

    auditCheck("F2 evaluation and assignment in a frame: outer variables, instance variables, shadowing, syntax errors") {
        var p: [String] = []
        let f = try newFix("""
        NSObject subclass: AuE [
            | count |
            init [ count := 10 ]
            count [ ^ count ]
            run: x [ | r | r := [:y | | t | t := 1. self halt. x + y + t + count] value: 2. ^ r ]
            inl: x [ | r | r := 0. x > 0 ifTrue: [ | t | t := 5. self halt. r := t + x ]. ^ r ]
            AuE class >> twice: n [ | v | v := n. self halt. ^ v * 2 ]
        ]
        wsVar := 1000
        """)
        var notes: [String] = []
        func ev(_ fr: STDebugFrame, _ s: String) -> String {
            do { return U(f.I.printString(try fr.evaluate(T(s)))) } catch let e as STError { return "error " + e.fullDescription } catch { return "error \(error)" }
        }
        var script: (STPause) -> Void = { _ in }
        let d = ScriptedDebugger(f.I) { pz, _ in
            if pz.level > 1 { return .proceed }
            script(pz)
            return .resume
        }
        // Block frame: read everything, assign outer variable, block temp, instance variable, workspace variable.
        script = { pz in
            let fr = pz.frames[0]
            notes.append(ev(fr, "x + y + t + count + wsVar"))
            notes.append(ev(fr, "x := 100. y := 20. t := 3. count := 4000. wsVar := 1. self count"))
            notes.append(ev(fr, "| x | x := 7. x"))               // a local temporary shadows the frame's x
            notes.append(ev(fr, "x"))
            notes.append(ev(fr, "^ 3"))
            notes.append(ev(fr, "x +"))
            notes.append(ev(fr, "[:q | q + x] value: 1"))
            notes.append(ev(fr, "newName := 5. newName"))
            notes.append(ev(fr, "thisIsUndefined foo"))
            notes.append(ev(fr, "self class name"))
            notes.append(ev(fr, "super description size > 0"))
            // The method frame under the block: r is nil there, x visible.
            notes.append(ev(pz.frames[1], "r printString , x printString"))
            notes.append(ev(pz.frames[1], "y"))
        }
        let r = f.r("AuE new run: 1")
        expect(&p, r == "4123", "result after assignments \(r)")
        let want = ["1014", "4000", "7", "100", "error", "error", "101", "5", "error", "'AuE'", "true", "'nil100'", "error"]
        for (i, w) in want.enumerated() where i < notes.count {
            expect(&p, w == "error" ? notes[i].hasPrefix("error") : notes[i] == w, "block frame eval #\(i): \(notes[i]) (expected \(w))")
        }
        expect(&p, notes.count == want.count, "notes \(notes)")
        expect(&p, f.r("wsVar") == "1" && f.r("newName") == "5", "workspace variables: \(f.r("wsVar")) \(f.r("newName"))")
        // Inlined block variables.
        notes = []
        script = { pz in
            let fr = pz.frames[0]
            notes.append(ev(fr, "t + x"))
            notes.append(ev(fr, "t := 50. t"))
            do { try fr.setVariable("x", makeNumber(8)); try fr.setVariable("count", makeNumber(1)); notes.append("set") } catch { notes.append("set failed \(error)") }
            do { try fr.setVariable("nope", nil); notes.append("set nope ok") } catch { notes.append("no nope") }
        }
        let r2 = f.r("| o | o := AuE new. (o inl: 2) + o count")
        expect(&p, notes == ["7", "50", "set", "no nope"], "inlined frame: \(notes)")
        expect(&p, r2 == "59", "inlined result \(r2)")
        // Class-side frame: self is the class, no instance variables.
        notes = []
        script = { pz in
            let fr = pz.frames[0]
            notes.append(ev(fr, "self name"))
            notes.append(ev(fr, "v := v + 1. n"))
            notes.append(ev(fr, "count"))
        }
        let r3 = f.r("AuE twice: 4")
        expect(&p, notes.count == 3 && notes[0] == "'AuE'" && notes[1] == "4", "class-side frame: \(notes)")
        expect(&p, r3 == "10", "class-side result \(r3)")
        // Undefined names are runtime errors: they pause (nested) like any error of an evaluation made in a tool.
        expect(&p, d.records.filter { $0.level > 1 }.map { $0.summary } == ["Error: undefined variable 'thisIsUndefined'", "Error: undefined variable 'y'", "Error: undefined variable 'count'"],
               "nested pauses: \(d.records.filter { $0.level > 1 }.map { $0.summary })")
        p += auditHealthy(f, d, "eval")
        return p
    }

    auditCheck("F3 an evaluation in a frame that fails: nested pause proceed / terminate / restart, then the outer continues") {
        var p: [String] = []
        for nested in ["proceed", "terminate", "restart", "return"] {
            let f = try newFix("Smalltalk at: #AuFlag put: true. NSObject subclass: AuN [ run [ | v | v := 1. self halt. ^ v ] bad [ ^ AuFlag ifTrue: [Smalltalk at: #AuFlag put: false. nil zork] ifFalse: [33] ] ]")
            var inner = ""
            let d = ScriptedDebugger(f.I) { pz, _ in
                if pz.level == 1 {
                    do { inner = f.I.printString(try pz.frames[0].evaluate(T("v := self bad. v"))) } catch let e as STTerminated { _ = e; inner = "terminated" } catch let e as STError {
                        inner = "error " + e.fullDescription
                    } catch { inner = "\(error)" }
                    return .resume
                }
                switch nested {
                case "terminate": return .terminate
                case "restart": return .restart(pz.frames[0])
                case "return": return .returnValue(pz.frames[0], makeNumber(44))
                default: return .proceed
                }
            }
            let r = f.r("AuN new run")
            let want = ["proceed": ("1", "error"), "terminate": ("1", "terminated"), "restart": ("33", "33"), "return": ("44", "44")][nested]!
            expect(&p, r == want.0, "\(nested): outer result \(r), expected \(want.0)")
            expect(&p, inner.hasPrefix(want.1), "\(nested): inner \(inner), expected \(want.1)")
            expect(&p, d.records.count == 2 && d.records[1].level == 2, "\(nested): \(d.trace)")
            expect(&p, d.records.count < 2 || d.records[1].frames.map { U($0) } == ["AuN>>bad", "doIt"], "\(nested): nested frames \(d.records.last?.frames ?? [])")
            p += auditState(f.I).map { "\(nested): " + $0 }
            p += auditHealthy(f, d, nested)
        }
        return p
    }
}

// MARK: - robustness, lifetime

func auditRobustness() {
    auditCheck("R1 deep stack: pause just under the recursion limit is fast; 'recursion too deep' does not pause") {
        var p: [String] = []
        let plain = try newFix("NSObject subclass: AuR [ down: n [ ^ n = 0 ifTrue: [nil zork] ifFalse: [1 + (self down: n - 1)] ] ]")
        let ms0 = milliseconds { _ = plain.r("AuR new down: \(plain.I.maxDepth - 100)") }
        let f = try newFix("NSObject subclass: AuR [ down: n [ ^ n = 0 ifTrue: [nil zork] ifFalse: [1 + (self down: n - 1)] ] forever: n [ ^ self forever: n + 1 ] ]")
        var frames = 0
        var evalInside = ""
        let d = ScriptedDebugger(f.I) { pz, _ in
            frames = pz.frames.count
            _ = pz.frames.map { $0.name }
            _ = pz.frames[0].variables
            _ = pz.frames[pz.frames.count / 2].variables
            evalInside = f.r("3 + 4")
            return .proceed
        }
        let n = f.I.maxDepth - 100
        let ms = milliseconds { _ = f.r("AuR new down: \(n)") }
        expect(&p, frames == n + 2, "frames \(frames), expected \(n + 2)")
        expect(&p, evalInside == "7", "evaluation while paused deep: \(evalInside)")
        expect(&p, ms < ms0 * 5 + 200, "pause with \(frames) frames took \(Int(ms)) ms (without a debugger \(Int(ms0)) ms)")
        let before = d.records.count
        let r = f.r("AuR new forever: 0")
        expect(&p, r.contains("recursion too deep") && d.records.count == before, "recursion too deep: \(r.prefix(60)), pauses \(d.records.count - before)")
        p += auditHealthy(f, d, "deep")
        return p
    }

    auditCheck("R2 paused frames and their objects are released after the pause") {
        var p: [String] = []
        let f = try newFix("NSObject subclass: AuM [ hold [ | big | big := NSMutableArray new. big add: NSObject new. self halt. ^ big count ] fail [ | big | big := NSMutableData dataWithLength: 1000. ^ big zork ] ]")
        weak var weakPause: STPause?
        weak var weakFrame: STDebugFrame?
        weak var weakTemp: AnyObject?
        weak var weakReceiver: AnyObject?
        var cmd: STDebugCommand = .resume
        let d = ScriptedDebugger(f.I) { pz, _ in
            weakPause = pz
            weakFrame = pz.frames[0]
            weakTemp = pz.frames[0].variables.first { $0.name == "big" }?.value
            weakReceiver = pz.frames[0].receiver
            _ = try? pz.frames[0].evaluate("big count")
            if case .terminate = cmd { return .terminate }
            if case .proceed = cmd { return .proceed }
            return .resume
        }
        for (label, src, c) in [("halt/resume", "AuM new hold", STDebugCommand.resume), ("error/proceed", "AuM new fail", .proceed), ("error/terminate", "AuM new fail", .terminate)] {
            cmd = c
            autoreleasepool { _ = f.r(src) }
            d.records = []
            expect(&p, weakPause == nil, "\(label): the STPause is still alive")
            expect(&p, weakFrame == nil, "\(label): the frame is still alive")
            expect(&p, weakTemp == nil, "\(label): the temporary of the paused frame is still alive")
            expect(&p, weakReceiver == nil, "\(label): the receiver of the paused frame is still alive")
        }
        // Footprint over many pause / restart cycles.
        let g = try newFix("Smalltalk at: #AuFlag put: true. NSObject subclass: AuM2 [ work: n [ | data | data := NSMutableData dataWithLength: 100000. ^ AuFlag ifTrue: [Smalltalk at: #AuFlag put: false. data zork] ifFalse: [n] ] ]")
        let d2 = ScriptedDebugger(g.I) { pz, _ in .restart(pz.frames[0]) }
        d2.limit = 100000
        func footprint() -> Double { Double(g.r("sys physFootprint")) ?? 0 }
        for _ in 0..<50 { autoreleasepool { _ = g.r("Smalltalk at: #AuFlag put: true. AuM2 new work: 1") }; d2.records = [] }
        let a = footprint()
        for _ in 0..<1000 { autoreleasepool { _ = g.r("Smalltalk at: #AuFlag put: true. AuM2 new work: 1") }; d2.records = [] }
        let b = footprint()
        expect(&p, b - a < 20_000_000, "footprint grew by \(Int((b - a) / 1024)) KB over 1000 pause/restart cycles (100 KB of data per cycle)")
        return p
    }

    auditCheck("R3 errors on a background thread do not pause and do not crash") {
        var p: [String] = []
        let f = try newFix("NSObject subclass: AuT [ boom [ ^ nil zork ] ]. t := AuT new")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        let obj = try f.object("t")!
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            // An ObjC caller on another thread reaches the Smalltalk method through its IMP.
            _ = (obj as! NSObject).perform(NSSelectorFromString("boom"))
            done.signal()
        }
        let deadline = Date().addingTimeInterval(3)
        var finished = false
        while Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if done.wait(timeout: .now()) == .success { finished = true; break }
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        expect(&p, finished, "the background call did not finish")
        expect(&p, d.records.filter { $0.frames.isEmpty }.isEmpty, "a pause without frames: \(d.trace)")
        p += auditState(f.I, strict: false)
        return p
    }

    auditCheck("R4 non-ASCII source: frame ranges are right in UTF-16 for text with Japanese and emoji before the position") {
        var p: [String] = []
        let f = try newFix("")
        var ranges: [(NSRange, String, Range<Int>)] = []
        let d = ScriptedDebugger(f.I) { pz, _ in
            let fr = pz.frames[0]
            ranges.append((fr.range, fr.source.text(0, fr.source.count), fr.offsets))
            return pz.canResume ? .stepOver : .proceed
        }
        _ = d
        let src = "\"日本語のコメント 🎉👨‍👩‍👧\" | 変数 | 変数 := '絵文字😀と𠮷野家'. 変数 zork"
        _ = f.r(src)
        if let (r, text, _) = ranges.first {
            let ns = text as NSString
            expect(&p, NSMaxRange(r) <= ns.length && ns.substring(with: r) == "zork", "error range gives '\(NSMaxRange(r) <= ns.length ? ns.substring(with: r) : "out of range")' (\(r))")
        } else { p.append("no pause") }
        ranges = []
        _ = f.r("NSObject subclass: AuJ [ run: 値 [ | 結果 | \"🎌 日本語のコメント 👨‍👩‍👧\" 結果 := '絵文字😀と𠮷' , 値. self halt: '止まる🛑'. ^ 結果 ] ]")
        _ = f.r("AuJ new run: 'x'")
        let texts = ranges.map { r, text, _ in NSMaxRange(r) <= (text as NSString).length ? (text as NSString).substring(with: r) : "out of range" }
        expect(&p, texts == ["halt:", "^ 結果"], "ranges in a method with non-ASCII names: \(texts)")
        return p
    }

    auditCheck("R5 interrupt pause: resume, step, terminate; state afterwards") {
        var p: [String] = []
        let f = try newFix("n := 0")
        var cmds: [STDebugCommand] = [.resume, .stepOver, .stepInto, .terminate]
        var reasons: [String] = []
        let d = ScriptedDebugger(f.I) { pz, _ in
            reasons.append(pz.summary)
            let c = cmds.isEmpty ? STDebugCommand.terminate : cmds.removeFirst()
            if case .resume = c {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { f.I.requestInterrupt() }
            }
            return c
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { f.I.requestInterrupt() }
        let r = f.r("[true] whileTrue: [n := n + 1]")
        expect(&p, r == "terminated", "result \(r)")
        expect(&p, reasons == ["interrupted", "interrupted", "step", "step"], "reasons \(reasons)")
        p += auditState(f.I)
        p += auditHealthy(f, d, "interrupt")
        return p
    }

    auditCheck("R6 halt without a debugger answers the receiver and prints nothing; suppressed inside printString") {
        var p: [String] = []
        let plain = try newFix("")
        expect(&p, plain.r("3 halt") == "3" && plain.r("(3 halt: 'x') + 1") == "4" && plain.r("nil halt") == "nil" && plain.r("sys halt == sys") == "true",
               "values: \(plain.r("3 halt")) \(plain.r("(3 halt: 'x') + 1")) \(plain.r("nil halt")) \(plain.r("sys halt == sys"))")
        expect(&p, plain.transcript.isEmpty && plain.handled.isEmpty && plain.warnings.isEmpty, "output: '\(plain.transcript)' \(plain.handled) \(plain.warnings)")
        // With a debugger: a description that halts or fails does not pause while printing, but pauses when called directly.
        let f = try newFix("NSObject subclass: AuD [ description [ self halt. ^ nil zork ] ]. NSObject subclass: AuD2 [ isEqual: o [ ^ nil zork ] hash [ ^ nil zork ] ]")
        let d = ScriptedDebugger(f.I) { pz, _ in pz.canResume ? .resume : .proceed }
        _ = f.r("AuD new printString")
        _ = f.r("AuD new displayString")
        _ = f.r("AuD new respondsTo: #foo")
        _ = f.r("(NSArray arrayWithObject: AuD new) printString")
        _ = f.r("(NSDictionary dictionaryWithObject: AuD new forKey: 'k') printString")
        expect(&p, d.records.isEmpty, "printing paused: \(d.trace)")
        _ = f.r("AuD new description")
        expect(&p, d.records.count == 2, "a direct call pauses for the halt and the error: \(d.trace)")
        p += auditHealthy(f, d, "print")
        return p
    }
}

// MARK: - more adversarial cases

/// A debugger that works inside every pause before it proceeds: reads all variables, evaluates in the frame,
/// calls Cocoa, and provokes a nested error (which it proceeds).
final class BusyDebugger: STDebugDelegate {
    var pauses = 0, nested = 0
    var problems: [String] = []
    func interpreter(_ I: STInterpreter, pausedWith p: STPause) -> STDebugCommand {
        if p.level > 1 { nested += 1; return .proceed }
        pauses += 1
        for f in p.frames.prefix(20) { _ = f.variables.map { I.printString($0.value) }; _ = f.range; _ = f.line }
        if let f0 = p.frames.first {
            do { _ = try f0.evaluate("self") } catch { problems.append("evaluate self failed: \(error)") }
        }
        do {
            let v = try I.evaluate("| auditArr | auditArr := NSMutableArray new. #(3 1 2) do: [:x | auditArr addObject: x]. (auditArr sortedArrayUsingSelector: #compare:) count + (#(1 2) inject: 0 into: [:a :b | a + b])", name: "audit")
            if I.printString(v) != "6" { problems.append("evaluation while paused gave \(I.printString(v))") }
        } catch { problems.append("evaluation while paused failed: \(error)") }
        do { _ = try I.evaluate("nil auditNestedZork", name: "audit"); problems.append("nested error did not fail") } catch {}
        return .proceed
    }
}

/// Child process mode (STALK_AUDIT_GOLDEN=1): the golden files with a debugger that is busy inside every pause.
func runAuditGoldenMode() -> Never {
    var problems: [String] = []
    let d = BusyDebugger()
    for file in files {
        let path = (goldenDir as NSString).appendingPathComponent(file)
        switch goldenProblems(path, debugger: d) {
        case .failure(let w): problems.append("\(file): \(w.why)")
        case .success(let (p, _)): if !p.isEmpty { problems.append("\(file):\n" + p.joined(separator: "\n")) }
        }
    }
    problems += d.problems
    if d.nested != d.pauses { problems.append("\(d.pauses) pauses but \(d.nested) nested pauses") }
    if problems.isEmpty {
        out("\(files.count) files identical with a busy debugger (\(d.pauses) pauses, \(d.nested) nested)")
        exit(0)
    }
    out(problems.joined(separator: "\n"))
    exit(1)
}

func auditMore() {
    auditCheck("G1 golden files give the same results with a debugger that evaluates inside every pause (child process)") {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        proc.arguments = ["zz-no-such-test"]
        var env = ProcessInfo.processInfo.environment
        env["STALK_AUDIT_GOLDEN"] = "1"
        proc.environment = env
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        try proc.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return proc.terminationStatus == 0 ? [] : ["exit \(proc.terminationStatus):\n" + String(text.suffix(3000))]
    }

    // Every kind of unhandled error pauses once (design 1-1: stop before unwinding), and proceed gives the plain result.
    auditCheck("X1 every kind of unhandled error pauses exactly once") {
        let setup = "NSObject subclass: AuK [ late [ ^ [:k | ^ k] ] ]. Smalltalk at: #AuBlock put: AuK new late"
        let plain = try newFix(setup)
        let plainTag = auTag
        let f = try newFix(setup)
        let tag = auTag
        defer { auTag = tag }
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        d.limit = 10000
        let cases = [
            "nil foo", "1/0", "3 zork: 4", "'abc' + 3", "3 + nil", "#(1 2) at: 9", "NSArray new objectAtIndex: 3",
            "NSString stringWithContentsOfFile: '/no/such/file.txt' encoding: 4 error: nil",
            "sys evaluate: 'nil foo'", "sys fileIn: '/no/such/file.st'",
            "Error signal: 'x'", "Error new signal", "self error: 'boom'", "[:a | a] value", "[:a | a] value: 1 value: 2",
            "undefinedThing + 1", "UndefinedClassName new", "AuBlock value: 3", "#{} at: #missing", "NSMutableArray new removeLastObject; removeObjectAtIndex: 4",
            "5 timesRepeat: 3", "3 perform: #nothingLikeThis", "NSObject new performSelector: #nothingLikeThis", "(NSObject new) valueForKey: 'nothingLikeThis'",
            "[1/0] on: 3 do: [:e | e]", "[1/0] ensure: 3", "3 ifTrue: [1]", "nil ifTrue: [1] ifFalse: [2]", "'abc' asSymbol value: 3",
            "NSObject subclass: #notAName", "(1 to: 3) collect: 7", "Error new return: 3", "Error new retry", "Error new pass",
            "NSNumber numberWithInteger: 'x'", "NSColor colorWithRed: 'a' green: 0 blue: 0 alpha: 1",
        ]
        var p: [String] = []
        for src in cases {
            let n = d.records.count
            auTag = plainTag
            let a = plain.r(src)
            auTag = tag
            let b = f.r(src)
            let got = d.records.count - n
            expect(&p, a == b, "\(src): plain \(a.prefix(100)) / debugger \(b.prefix(100))")
            if a.hasPrefix("error") {
                expect(&p, got == 1, "\(src): \(got) pause(s) for \(b.prefix(110)) \(d.records.dropFirst(n).map { $0.frames })")
            } else {
                expect(&p, got == 0, "\(src): no error (\(a.prefix(60))) but \(got) pause(s)")
            }
            p += auditState(f.I).map { "\(src): " + $0 }
        }
        return p
    }

    // A syntax error raised while code runs (sys evaluate:, sys fileIn: of a broken file) is an unhandled error like
    // any other: the workspace reports it, so the debugger should stop before unwinding (design 1-1, 4.2).
    auditCheck("X1b a syntax error raised at run time (sys evaluate:) pauses") {
        let f = try newFix("NSObject subclass: AuY [ load: text [ | r | r := sys evaluate: text. ^ r ] ]")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        let r = f.r("AuY new load: '3 +'")
        var p: [String] = []
        expect(&p, r.hasPrefix("error SyntaxError"), "result \(r)")
        expect(&p, d.records.count == 1, "\(d.records.count) pause(s) for \(r)")
        let quiet = f.r("[AuY new load: '3 +'] on: Error do: [:e | -1]")
        expect(&p, quiet == "-1" && d.records.count <= 1, "handled: \(quiet)")
        return p
    }

    auditCheck("X2 pauses nest up to 8 levels; the ninth error is reported in one line and proceeds") {
        var p: [String] = []
        let f = try newFix("")
        var levels: [Int] = []
        var results: [String] = []
        let d = ScriptedDebugger(f.I) { pz, _ in
            levels.append(pz.level)
            results.append(f.r("nil zork\(pz.level)"))
            return .proceed
        }
        d.limit = 100
        let r = f.r("nil zork0")
        expect(&p, levels == Array(1...8), "levels \(levels)")
        expect(&p, results.count == 8 && results.allSatisfy { $0.hasPrefix("error MessageNotUnderstood") }, "results \(results.map { $0.prefix(40) })")
        expect(&p, r.hasPrefix("error MessageNotUnderstood"), "outer \(r)")
        expect(&p, f.transcript.components(separatedBy: "\n").filter { $0.contains("debugger not opened") }.count == 1, "transcript '\(f.transcript)'")
        p += auditHealthy(f, d, "nesting")
        return p
    }

    // Design 4.4: terminate is not caught by on:do:. An ensure: block that fails with a handled error while the
    // termination unwinds must not cancel the termination.
    auditCheck("X3 terminate survives an ensure: block that raises a handled error") {
        var p: [String] = []
        let f = try newFix("after := 0")
        let d = ScriptedDebugger(f.I) { _, _ in .terminate }
        let r = f.r("[[self halt. 1] ensure: [nil zork]] on: MessageNotUnderstood do: [:e | 5]. after := 1. after")
        expect(&p, r == "terminated", "result \(r) (after = \(f.r("after")))")
        expect(&p, d.records.count == 1, d.trace)
        let g = try newFix("after := 0")
        var first = true
        let d2 = ScriptedDebugger(g.I) { pz, _ in
            defer { first = false }
            return first ? .returnValue(pz.frames.last!, makeNumber(9)) : .proceed
        }
        // The same for returnValue from the doIt: the value 9 must win over the handler's 5.
        let r2 = g.r("[[1/0] ensure: [nil zork]] on: MessageNotUnderstood do: [:e | 5]")
        expect(&p, r2 == "9", "returnValue through a failing ensure: \(r2) \(d2.records.map { $0.summary })")
        return p
    }

    // A callback boundary with no enclosing foreign call but with Smalltalk running underneath (host code calling
    // back, NOTES 3 "deferredUnwind"): the deferred unwind must not outlive the evaluation it belongs to.
    auditCheck("X4 a deferred terminate / restart does not leak out of a host callback into the next evaluation") {
        var p: [String] = []
        for cmd in ["terminate", "restart", "return"] {
            let f = try newFix("NSObject subclass: AuQ [ action: s [ ^ sys loadUI: [nil zork] ] next [ ^ 7 ] ]. o := AuQ new")
            f.I.hostPrimitives["loadUI:"] = { I, a in I.callbackValue(a[0] as! STBlock); return nil }
            var first = true
            let d = ScriptedDebugger(f.I) { pz, _ in
                guard first else { return .proceed }
                first = false
                // The doIt-less callback: frames are block, action:.
                switch cmd {
                case "terminate": return .terminate
                case "restart": return .restart(pz.frames[0])       // the block frame is gone by the time it is thrown
                default: return .returnValue(pz.frames[0], nil)
                }
            }
            let o = try f.object("o")
            f.I.callbackSend(o, "action:", [nil])
            let n = d.records.count
            if cmd == "terminate" { p += auditState(f.I, strict: false).map { "\(cmd): right after the callback: " + $0 } }
            let v = f.r("o next. 3 + 4")
            expect(&p, v == "7", "\(cmd): the next evaluation gave \(v)")
            expect(&p, d.records.count == n, "\(cmd): the next evaluation paused")
            f.I.callbackSend(o, "next", [])
            p += auditState(f.I, strict: false).map { "\(cmd): at the end: " + $0 }
            if cmd != "restart" { expect(&p, f.handled.isEmpty, "\(cmd): reports \(f.handled) warnings \(f.warnings)") }
        }
        return p
    }
}

// MARK: - performance (design 6: the cost without a debugger; here also with an idle debugger attached)

func auditPerformance() {
    auditCheck("P1 timings with an idle debugger attached are within 10% of no debugger (numbers are printed)") {
        let setup = "NSObject subclass: AuBench [ fib: n [ ^ n < 2 ifTrue: [n] ifFalse: [(self fib: n - 1) + (self fib: n - 2)] ] id: x [ ^ x ] ]. bench := AuBench new"
        let benches: [(String, String)] = [
            ("loop1M", "| s | s := 0. 1 to: 1000000 do: [:i | s := s + i]. s"),
            ("add200k", "| a | a := NSMutableArray new. 1 to: 200000 do: [:i | a add: i printString size]. a size"),
            ("fib25", "bench fib: 25"),
            ("blocks300k", "| s | s := 0. (1 to: 300000) do: [:i | s := s + (bench id: i)]. s"),
            ("ondo100k", "1 to: 100000 do: [:i | [i / (i \\\\ 50)] on: ZeroDivide do: [:e | 0]]"),
            ("enum200k", "| s arr | s := 0. arr := (1 to: 200000) asArray. arr enumerateObjectsUsingBlock: [:o :i :stop | s := s + o]. s"),
        ]
        let plain = try newFix(setup)
        let plainTag = auTag
        let dbg = try newFix(setup)
        let dbgTag = auTag
        defer { auTag = dbgTag }
        let d = ScriptedDebugger(dbg.I) { _, _ in .proceed }
        var p: [String] = []
        var lines: [String] = []
        for (name, src) in benches {
            var a = Double.infinity, b = Double.infinity
            for _ in 0..<3 {
                auTag = plainTag
                a = min(a, milliseconds { _ = plain.r(src) })
                auTag = dbgTag
                b = min(b, milliseconds { _ = dbg.r(src) })
            }
            lines.append("\(name) \(Int(a)) / \(Int(b)) ms")
            expect(&p, b < a * 1.10 + 5, "\(name): \(Int(a)) ms without, \(Int(b)) ms with an idle debugger")
        }
        print("     audit P1 (no debugger / idle debugger, best of 3): " + lines.joined(separator: ", "))
        expect(&p, d.records.isEmpty, "pauses during the benchmarks: \(d.trace)")
        return p
    }
}

// MARK: - the example scripts under Examples/ with a counting debugger (design 4.6: no pause without a visible error)

func auditExamples() {
    auditCheck("E1 example scripts: a pause exactly for every statement that ends in an error, none for handled errors") {
        let scripts = ["02_Hello/hello.st", "04_Messages/messages.st", "05_Values/values.st", "06_Blocks/blocks.st", "07_Collections/collections.st",
                       "08_Classes/Counter.st", "08_Classes/Extensions.st", "08_Classes/main.st", "09_Exceptions/exceptions.st", "10_Cocoa/cocoa.st",
                       "11_FirstProject/Greeter.st", "11_FirstProject/main.st", "19_FileIO/fileio.st", "22_Debugging/errors.st"]
        var p: [String] = []
        var totalPauses = 0, totalErrors = 0
        for rel in scripts {
            let path = (root as NSString).appendingPathComponent("Examples/" + rel)
            guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { p.append("cannot read \(rel)"); continue }
            let I = STInterpreter()
            I.transcriptOutput = { _ in }
            var handled = 0
            I.errorHandler = { _ in handled += 1 }
            I.warningHandler = { _ in }
            I.currentDirectory = (path as NSString).deletingLastPathComponent
            let d = ScriptedDebugger(I) { _, _ in .proceed }
            d.limit = 100000
            guard let unit = try? I.compile(text, name: (rel as NSString).lastPathComponent, path: path) else { p.append("\(rel) does not compile"); continue }
            var failing = 0
            var nested = 0
            for s in unit.statements {
                let before = d.records.count
                var failed = false
                do { _ = try I.run(s) } catch { failed = true }
                let got = d.records.count - before
                if failed { failing += 1 }
                if got != (failed ? 1 : 0) {
                    p.append("\(rel): a statement that \(failed ? "failed" : "succeeded") paused \(got) time(s): \(d.records.dropFirst(before).map { $0.summary + " in " + $0.frames.prefix(3).joined(separator: " < ") })")
                }
            }
            nested = d.records.filter { $0.level != 1 }.count
            if nested > 0 { p.append("\(rel): \(nested) nested pauses") }
            totalPauses += d.records.count
            totalErrors += failing + handled
            p += auditState(I, strict: false).map { "\(rel): " + $0 }
        }
        try? FileManager.default.removeItem(atPath: (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-book-ch10.txt"))
        print("     audit E1: \(scripts.count) example scripts, \(totalPauses) pauses, \(totalErrors) statements / callbacks that ended in an error")
        return p
    }
}

// MARK: - round 2: variations on the fixes (2026-11-28)

func auditRound2() {
    let into = STDebugCommand.stepInto

    // Fix 6: ensure: / ifCurtailed: blocks while a debugger command unwinds.
    auditCheck("N1 cleanup blocks during a debugger unwind: nested, handled inside, halting, non-local return, restart") {
        var p: [String] = []
        let setup = """
        Smalltalk at: #AuLog put: NSMutableArray new. Smalltalk at: #AuFail put: true.
        NSObject subclass: AuN1 [
            nested [ ^ [[[self boom] ensure: [AuLog add: #e1. nil zork1. AuLog add: #notReached]] ifCurtailed: [AuLog add: #c2. 1/0]] ensure: [AuLog add: #e3] ]
            handledInside [ ^ [self boom] ensure: [AuLog add: ([nil zork] on: MessageNotUnderstood do: [:e | #handled]). AuLog add: #after] ]
            halting [ ^ [self boom] ensure: [self halt. AuLog add: #afterHalt] ]
            nonLocal [ [self boom] ensure: [^ 5]. ^ 6 ]
            viaCallback [ ^ [self boom] ensure: [#(1) enumerateObjectsUsingBlock: [:o :i :s | nil inCallback]. AuLog add: #notReached] ]
            boom [ ^ AuFail ifTrue: [Smalltalk at: #AuFail put: false. nil zork] ifFalse: [7] ]
            outer: sel [ | r | r := self perform: sel. AuLog add: #outerDone. ^ r ]
        ]
        """
        struct Case { let sel: String; let cmd: String; let result: String; let log: String; let warnings: Int }
        let cases = [
            Case(sel: "nested", cmd: "terminate", result: "terminated", log: "#(#e1 #c2 #e3)", warnings: 2),
            Case(sel: "nested", cmd: "return", result: "77", log: "#(#e1 #c2 #e3 #outerDone)", warnings: 2),
            Case(sel: "nested", cmd: "restart", result: "error ZeroDivide: division by zero", log: "#(#e1 #c2 #e3 #e1 #notReached #e3 #outerDone)", warnings: 2),
            Case(sel: "handledInside", cmd: "terminate", result: "terminated", log: "#(#handled #after)", warnings: 0),
            Case(sel: "handledInside", cmd: "restart", result: "7", log: "#(#handled #after #handled #after #outerDone)", warnings: 0),
            Case(sel: "halting", cmd: "terminate", result: "terminated", log: "#(#afterHalt)", warnings: 0),
            Case(sel: "nonLocal", cmd: "terminate", result: "terminated", log: "#()", warnings: 1),
            Case(sel: "nonLocal", cmd: "return", result: "77", log: "#(#outerDone)", warnings: 1),
            Case(sel: "viaCallback", cmd: "terminate", result: "terminated", log: "#()", warnings: 1),
            Case(sel: "viaCallback", cmd: "restart", result: "error MessageNotUnderstood: nil does not understand #inCallback (sending messages to nil is an error)", log: "#(#outerDone)", warnings: 1),
        ]
        for c in cases {
            let f = try newFix(setup)
            var first = true
            let d = ScriptedDebugger(f.I) { pz, _ in
                guard first else { return pz.canResume ? .resume : .proceed }
                first = false
                guard let fr = pz.frame("AuN1>>\(c.sel)") else { return .proceed }
                switch c.cmd {
                case "terminate": return .terminate
                case "return": return .returnValue(fr, makeNumber(77))
                default: return .restart(fr)
                }
            }
            let r = f.r("AuN1 new outer: #\(c.sel)")
            let label = "\(c.sel)/\(c.cmd)"
            expect(&p, r == c.result, "\(label): result \(r), expected \(c.result)")
            // In the restart cases the second run has no failure: the cleanup blocks run normally (their errors are real then).
            if c.cmd != "restart" || c.sel == "handledInside" {
                expect(&p, f.r("AuLog") == c.log, "\(label): log \(f.r("AuLog")), expected \(c.log)")
                expect(&p, d.records.count == 1, "\(label): \(d.records.count) pauses \(d.records.map { $0.summary })")
                expect(&p, f.warnings.count == c.warnings, "\(label): \(f.warnings.count) warning(s), expected \(c.warnings): \(f.warnings)")
            }
            expect(&p, f.handled.isEmpty, "\(label): error handler got \(f.handled)")
            // The first unwind (restart) reported the failing cleanup blocks; on the second run they fail for real.
            if c.cmd == "restart" { expect(&p, f.warnings.count == c.warnings, "\(label): \(f.warnings.count) warning(s): \(f.warnings)") }
            p += auditState(f.I).map { "\(label): " + $0 }
            p += auditHealthy(f, d, label)
        }
        // Outside a debugger unwind (Proceed) a failing ensure: block is an ordinary error: it pauses and wins, as without a debugger.
        let plain = try newFix("")
        let a = plain.r("[1/0] ensure: [nil zork]")
        let f = try newFix("")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        let b = f.r("[1/0] ensure: [nil zork]")
        expect(&p, a == b && b.hasPrefix("error MessageNotUnderstood") && d.records.map { $0.summary.prefix(10) } == ["ZeroDivide", "MessageNot"], "proceed: plain \(a) / debugger \(b), pauses \(d.records.map { $0.summary })")
        expect(&p, f.warnings.isEmpty, "proceed: warnings \(f.warnings)")
        return p
    }

    // Fixes 2/3: callbacks entered with nothing running are top levels; one entered while paused must not disturb the paused evaluation.
    auditCheck("N2 callbacks: nested callbacks, a block entered from a timer, a method IMP entered from ObjC, a callback while paused") {
        var p: [String] = []
        let setup = """
        NSObject subclass: AuN2 [
            action: s [ | t | t := 0. #(1 2) enumerateObjectsUsingBlock: [:o :i :stop | t := t + (self performSelector: #leaf)]. ^ t ]
            leaf [ self halt. ^ 1 ]
            plain [ ^ 2 ]
            stepped [ | a | self halt. a := 1. a := a + 1. a := [a / 0] on: ZeroDivide do: [:e | 9]. ^ a ]
        ]
        o := AuN2 new
        """
        // (a) step / terminate inside nested callbacks under a host callback.
        for cmd in ["into", "terminate", "out"] {
            let f = try newFix(setup)
            let d = ScriptedDebugger(f.I) { _, _ in cmd == "into" ? .stepInto : cmd == "out" ? .stepOut : .terminate }
            d.limit = 60
            let o = try f.object("o")
            f.I.callbackSend(o, "action:", [nil])
            p += auditState(f.I).map { "(a) \(cmd): after the callback: " + $0 }
            let n = d.records.count
            f.I.callbackSend(o, "plain", [])
            expect(&p, f.r("3 + 4") == "7" && d.records.count == n, "(a) \(cmd): later activity paused: \(d.records.dropFirst(n).map { $0.description })")
            expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "(a) \(cmd): reports \(f.handled) \(f.warnings)")
        }
        // (b) a block trampoline entered from the run loop (NSTimer), (c) a method IMP entered from ObjC.
        for entry in ["timer", "imp", "send"] {
            for cmd in ["into", "terminate"] {
                let f = try newFix(setup)
                let d = ScriptedDebugger(f.I) { _, _ in cmd == "into" ? .stepInto : .terminate }
                d.limit = 30
                let o = try f.object("o")!
                var threw = ""
                switch entry {
                case "timer":
                    _ = f.r("NSTimer scheduledTimerWithTimeInterval: 0.01 repeats: false block: [:tm | o leaf. o plain]")
                    let end = Date().addingTimeInterval(1)
                    while d.records.isEmpty && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
                case "imp":
                    _ = (o as! NSObject).perform(NSSelectorFromString("leaf"))
                default:
                    do { _ = try f.I.send(o, "leaf", []) } catch { threw = "\(type(of: error))" }
                }
                let label = "(\(entry)) \(cmd)"
                expect(&p, !d.records.isEmpty, "\(label): no pause")
                if entry == "send" { expect(&p, threw == (cmd == "terminate" ? "STTerminated" : ""), "\(label): send threw '\(threw)'") }
                p += auditState(f.I).map { "\(label): after: " + $0 }
                let n = d.records.count
                expect(&p, f.r("o plain") == "2" && d.records.count == n, "\(label): the next evaluation paused: \(d.records.dropFirst(n).map { $0.description })")
                expect(&p, f.handled.isEmpty && f.warnings.isEmpty, "\(label): reports \(f.handled) \(f.warnings)")
            }
        }
        // (d) a callback (and a host send) entered while an evaluation is paused must not clear that evaluation's
        // step state or handlers.
        let f = try newFix(setup)
        let o = try f.object("o")
        var stops: [String] = []
        let d = ScriptedDebugger(f.I) { pz, i in
            stops.append(auditFrames(ScriptedDebugger.Record(summary: pz.summary, level: pz.level, frames: pz.frames.map { $0.name },
                                                             snippet: pz.frames[0].source.text(pz.frames[0].offsets.lowerBound, pz.frames[0].offsets.upperBound), vars: [], canResume: pz.canResume)))
            if pz.level == 1 {
                f.I.callbackSend(o, "plain", [])
                _ = try? f.I.send(o, "plain", [])
                _ = f.r("o plain")
            }
            return i < 3 ? .stepOver : .resume
        }
        let r = f.r("o stepped")
        expect(&p, stops == ["AuN2>>stepped:halt", "AuN2>>stepped:a := 1", "AuN2>>stepped:a := a + 1", "AuN2>>stepped:a := [a / 0] on: ZeroDivide do: [:e | 9]"], "(d) stops \(stops)")
        expect(&p, r == "9" && d.records.count == 4, "(d) result \(r), \(d.records.count) pauses")
        p += auditState(f.I)
        return p
    }

    // Decision C: a debugger attached in the middle of an evaluation.
    auditCheck("N3 attaching a debugger in the middle of an evaluation: no handled error pauses, pausing returns afterwards") {
        var p: [String] = []
        let setup = "NSObject subclass: AuN3 [ go [ ^ [sys loadUI: nil. self halt: 'h'. 1/0] on: ZeroDivide do: [:e | -1] ] bad [ sys loadUI: nil. ^ nil zork ] ]. o := AuN3 new"
        for root in ["run", "callbackSend", "send"] {
            let f = try newFix(setup)
            var d: ScriptedDebugger?
            var seen: [String] = []
            f.I.hostPrimitives["loadUI:"] = { I, _ in
                if d == nil { d = ScriptedDebugger(I) { pz, _ in seen.append(pz.summary); return pz.canResume ? .resume : .proceed } }
                return nil
            }
            let o = try f.object("o")
            var r = ""
            switch root {
            case "run": r = f.r("o go")
            case "callbackSend": r = f.I.printString(f.I.callbackSend(o, "go", []))
            default: r = f.I.printString(try f.I.send(o, "go", []))
            }
            expect(&p, r == "-1", "\(root): result \(r)")
            expect(&p, seen == ["halt: h"], "\(root): a handled error must not pause, halt does: \(seen)")
            p += auditState(f.I).map { "\(root): " + $0 }
            expect(&p, !f.I.debug.handlersIncomplete, "\(root): handlersIncomplete still set after the evaluation ended")
            // Afterwards: unhandled errors pause, handled ones do not.
            seen = []
            _ = f.r("[1/0] on: ZeroDivide do: [:e | 0]")
            _ = f.r("nil zork")
            f.I.callbackSend(o, "bad", [])
            expect(&p, seen.count == 2 && seen.allSatisfy { $0.hasPrefix("MessageNotUnderstood") }, "\(root): afterwards \(seen)")
        }
        // Detach and re-attach inside one evaluation whose on:do: was entered while attached.
        let f = try newFix("NSObject subclass: AuN3b [ go [ ^ [sys loadUI: nil. [1/0] on: MessageNotUnderstood do: [:e | 0]] on: ZeroDivide do: [:e | -2] ] ]")
        var seen: [String] = []
        let d = ScriptedDebugger(f.I) { pz, _ in seen.append(pz.summary); return .proceed }
        f.I.hostPrimitives["loadUI:"] = { I, _ in I.debugDelegate = nil; I.debugDelegate = d; return nil }
        let r = f.r("AuN3b new go")
        expect(&p, r == "-2" && seen.isEmpty, "re-attach inside on:do:: result \(r), pauses \(seen)")
        p += auditState(f.I)
        _ = f.r("nil zork")
        expect(&p, seen.count == 1, "re-attach: afterwards \(seen)")
        // A delegate that is deallocated (weak reference) and replaced.
        let g = try newFix("")
        var d2: ScriptedDebugger? = ScriptedDebugger(g.I) { _, _ in .proceed }
        _ = d2
        d2 = nil
        expect(&p, g.r("[1/0] on: ZeroDivide do: [:e | 3]") == "3" && g.r("nil zork").hasPrefix("error"), "no delegate: plain behaviour")
        var seen3: [String] = []
        let d3 = ScriptedDebugger(g.I) { pz, _ in seen3.append(pz.summary); return .proceed }
        _ = d3
        _ = g.r("[1/0] on: ZeroDivide do: [:e | 3]"); _ = g.r("nil zork")
        expect(&p, seen3.count == 1, "after replacing a deallocated delegate: \(seen3)")
        p += auditState(g.I)
        return p
    }

    // Fix 7: the range of a step pause is the whole statement.
    auditCheck("N4 statement ranges: cascades, several lines, statements ending in ) or ], comments, nested parentheses") {
        let f = try newFix("""
        NSObject subclass: AuN4 [
            run: a [ | x s |
                self halt.
                "a comment before" x := (a + 1).
                s := NSMutableArray new.
                s add: 1; add: (2 + 3); yourself.
                x := s inject: 0
                       into: [:acc :e |
                           acc + e].
                ((x > 0)) ifTrue: [x := x + 1].
                (s at: 0) printString.
                x := #(1 2) collect: [:e | e].
                -3 abs.
                x := (a max: 2) + (a min: 3).
                ^ (x)
            ]
        ]
        """)
        let d = ScriptedDebugger(f.I) { pz, _ in pz.frames[0].name.hasPrefix("[]") ? .stepOut : .stepOver }
        d.limit = 60
        _ = f.r("AuN4 new run: 1")
        let got = d.records.filter { !$0.frames[0].hasPrefix("[]") }.map { $0.snippet.split(whereSeparator: { $0 == "\n" }).map { $0.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }
        let want = ["halt", "x := (a + 1)", "s := NSMutableArray new", "s add: 1; add: (2 + 3); yourself", "x := s inject: 0 into: [:acc :e | acc + e]",
                    "((x > 0)) ifTrue: [x := x + 1]", "x := x + 1", "(s at: 0) printString", "x := #(1 2) collect: [:e | e]", "-3 abs", "x := (a max: 2) + (a min: 3)", "^ (x)"]
        var p: [String] = []
        expect(&p, got == want, "statement ranges:\n   got  \(got)\n   want \(want)")
        _ = into
        return p
    }

    // Fix A: syntax errors raised while code runs.
    auditCheck("N5 run-time syntax error in sys fileIn: — restart after fixing the file, proceed, terminate, handled") {
        var p: [String] = []
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-audit-n5-\(getpid())")
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let file = (dir as NSString).appendingPathComponent("broken.st")
        for cmd in ["restart", "proceed", "terminate", "handled"] {
            try "Smalltalk at: #N5Value put: (3 + ".write(toFile: file, atomically: true, encoding: .utf8)
            let f = try newFix("NSObject subclass: AuN5 [ load: path [ sys fileIn: path. ^ (Smalltalk at: #N5Value) + 1 ] ]")
            var frames: [String] = []
            let d = ScriptedDebugger(f.I) { pz, _ in
                frames = pz.names
                switch cmd {
                case "restart":
                    try? "Smalltalk at: #N5Value put: (3 + 4)".write(toFile: file, atomically: true, encoding: .utf8)
                    return .restart(pz.frame("AuN5>>load:") ?? pz.frames[0])
                case "terminate": return .terminate
                default: return .proceed
                }
            }
            let src = cmd == "handled" ? "[AuN5 new load: '\(file)'] on: Error do: [:e | e class name]" : "AuN5 new load: '\(file)'"
            let r = f.r(src)
            let want = ["restart": "8", "proceed": "error SyntaxError", "terminate": "terminated", "handled": "'SyntaxError'"][cmd]!
            expect(&p, r.hasPrefix(want), "\(cmd): result \(r.prefix(80)), expected \(want)")
            expect(&p, d.records.count == (cmd == "handled" ? 0 : 1), "\(cmd): \(d.records.count) pause(s) \(d.records.map { $0.summary.prefix(50) })")
            if cmd == "proceed" { expect(&p, frames.first == "AuN5>>load:", "frames \(frames)") }
            p += auditState(f.I).map { "\(cmd): " + $0 }
        }
        // A top-level syntax error (nothing running) does not pause.
        let f = try newFix("")
        let d = ScriptedDebugger(f.I) { _, _ in .proceed }
        expect(&p, f.r("3 + ").hasPrefix("error SyntaxError") && d.records.isEmpty, "top-level syntax error paused")
        return p
    }

    // Decision B (design 4.2, changed 2026-11-28): Proceed and resume on an interrupt pause continue; without a debugger ⌘. is Interrupted.
    auditCheck("N6 interrupt: Proceed continues, Terminate stops, no debugger gives Interrupted") {
        var p: [String] = []
        let f = try newFix("n := 0")
        var summaries: [String] = []
        var cmds: [STDebugCommand] = [.proceed, .resume, .terminate]
        var nAtPause: [String] = []
        let d = ScriptedDebugger(f.I) { pz, _ in
            summaries.append(pz.summary)
            nAtPause.append(f.I.printString(f.I.workspaceValue("n")))
            let c = cmds.removeFirst()
            if !cmds.isEmpty { DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { f.I.requestInterrupt() } }
            return c
        }
        _ = d
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { f.I.requestInterrupt() }
        let r = f.r("[true] whileTrue: [n := n + 1]")
        expect(&p, r == "terminated" && summaries == ["interrupted", "interrupted", "interrupted"], "result \(r), pauses \(summaries)")
        let ns = nAtPause.compactMap { Int($0) }
        expect(&p, ns.count == 3 && ns[0] < ns[1] && ns[1] < ns[2], "the loop ran on after Proceed and resume: n at the pauses \(nAtPause)")
        p += auditState(f.I)
        let plain = try newFix("n := 0")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { plain.I.requestInterrupt() }
        let r2 = plain.r("[true] whileTrue: [n := n + 1]")
        expect(&p, r2.hasPrefix("error Interrupted"), "no debugger: \(r2)")
        return p
    }
}
