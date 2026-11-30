import Foundation
import STalkCore

// stalk-test: unit checks (lexer/parser), golden tests (Tests/golden/*.st) and runner checks
// (acceptance criteria 11 and 12). Exits non-zero if anything fails.

func out(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }

final class Tally {
    var passed = 0, failed = 0
    var failures: [String] = []
    func pass(_ name: String, _ detail: String = "") { passed += 1; out("PASS \(name)\(detail.isEmpty ? "" : "  " + detail)") }
    func fail(_ name: String, _ why: String) { failed += 1; failures.append(name); out("FAIL \(name)\n     \(why.replacingOccurrences(of: "\n", with: "\n     "))") }
}

let args = Array(CommandLine.arguments.dropFirst())
let filter = args.first { !$0.hasPrefix("-") }
let unit = Tally(), golden = Tally(), runner = Tally()

// MARK: - unit checks

func unitCheck(_ name: String, _ body: () throws -> (Bool, String)) {
    if let f = filter, !name.contains(f), !"unit".contains(f) { return }
    do {
        let (ok, detail) = try body()
        ok ? unit.pass("unit: " + name) : unit.fail("unit: " + name, detail)
    } catch let e as STError {
        unit.fail("unit: " + name, "unexpected error: " + e.fullDescription)
    } catch {
        unit.fail("unit: " + name, "unexpected error: \(error)")
    }
}

func tokensEqual(_ src: String, _ expected: [String]) -> () throws -> (Bool, String) {
    { let t = try STDebug.tokens(src); return (t == expected, "got \(t)") }
}
func parsesTo(_ src: String, _ expected: String) -> () throws -> (Bool, String) {
    { let t = try STDebug.parse(src); return (t == expected, "got \(t)") }
}
func compilesTo(_ src: String, _ expected: String) -> () throws -> (Bool, String) {
    { let t = try STDebug.compile(src); return (t == expected, "got \(t)") }
}
func syntaxErrorAt(_ src: String, _ line: Int, _ col: Int, _ fragment: String) -> () throws -> (Bool, String) {
    {
        do { _ = try STDebug.parse(src) } catch let e as STSyntaxError {
            let ok = e.line == line && e.column == col && e.effectiveMessageText.contains(fragment)
            return (ok, "got line \(e.line) column \(e.column): \(e.effectiveMessageText)")
        }
        return (false, "no syntax error")
    }
}

unitCheck("lex integers and radix", tokensEqual("42 16r1F 2r1010 36rZZ", ["integer:42", "integer:16r1F", "integer:2r1010", "integer:36rZZ"]))
unitCheck("lex floats", tokensEqual("3.14 1e10 1.5e-3 2.0", ["float:3.14", "float:1e10", "float:1.5e-3", "float:2.0"]))
unitCheck("lex string with quote", tokensEqual("'it''s'", ["string:it's"]))
unitCheck("lex symbols", tokensEqual("#foo #at:put: #+ #'hello world' #->", ["symbol:foo", "symbol:at:put:", "symbol:+", "symbol:hello world", "symbol:->"]))
unitCheck("lex characters", tokensEqual("$a $  $'", ["character:a", "character: ", "character:'"]))
unitCheck("lex keyword vs assign", tokensEqual("a:=b at: c", ["identifier:a", "assign::=", "identifier:b", "keyword:at:", "identifier:c"]))
unitCheck("lex binary operators", tokensEqual("a <= b ~= c -> d , e \\\\ f // g", ["identifier:a", "binary:<=", "identifier:b", "binary:~=", "identifier:c", "binary:->", "identifier:d", "binary:,", "identifier:e", "binary:\\\\", "identifier:f", "binary://", "identifier:g"]))
unitCheck("lex brackets and specials", tokensEqual("#( #{ { } [ ] ( ) ^ . ; : |", ["literalArrayStart:#(", "dictStart:#{", "lbrace:{", "rbrace:}", "lbracket:[", "rbracket:]", "lparen:(", "rparen:)", "caret:^", "period:.", "semicolon:;", "colon::", "bar:|"]))
unitCheck("lex comments are skipped", tokensEqual("1 \"comment\" 2", ["integer:1", "integer:2"]))
unitCheck("lex operator then negative literal", tokensEqual("3--4", ["integer:3", "binary:-", "binary:-", "integer:4"]))
unitCheck("parse precedence", parsesTo("1 + 2 * 3 max: 4 abs", "(max: (* (+ 1 2) 3) (abs 4))"))
unitCheck("parse negative literal", parsesTo("3 - -4. x := -7", "(- 3 -4) (:= x -7)"))
unitCheck("parse keyword message", parsesTo("d at: 1 put: 2", "(at:put: d 1 2)"))
unitCheck("parse cascade", parsesTo("Transcript show: 'a'; cr; show: 'b'", "(cascade Transcript (show: 'a') (cr) (show: 'b'))"))
unitCheck("parse cascade on unary chain", parsesTo("a foo bar; baz", "(cascade (foo a) (bar) (baz))"))
unitCheck("parse block with params and temps", parsesTo("[:x :y | | t | t := x. ^ t + y]", "(block (x y) (t) (:= t x) (^ (+ t y)))"))
unitCheck("parse empty blocks", parsesTo("[] value. [:x | ] value: 1", "(value (block () ())) (value: (block (x) ()) 1)"))
unitCheck("parse literal array", parsesTo("#(1 $a 'str' #sym foo at:put: (2 3) #(4) true false nil -5 3.5)", "#(1 'a' 'str' #sym #foo #at:put: #(2 3) #(4) true false nil -5 3.5)"))
unitCheck("parse dynamic array", parsesTo("{1. 2 + 3. x}", "(array 1 (+ 2 3) x)"))
unitCheck("parse dictionary literal", parsesTo("#{#a -> 1. 'b' -> (2 + 3)}", "(dict (#a 1) ('b' (+ 2 3)))"))
unitCheck("parse point and rectangle", parsesTo("1 @ 2 extent: 3 @ 4", "(extent: (@ 1 2) (@ 3 4))"))
unitCheck("parse temporaries and statements", parsesTo("| a b | a := 1. b := a. ^ b", "(temps a b) (:= a 1) (:= b a) (^ b)"))
unitCheck("parse pseudo variables", parsesTo("self. super. thisContext. nil. true. false", "self super thisContext nil true false"))
unitCheck("parse binary bar operator", parsesTo("a | b & c", "(& (| a b) c)"))
unitCheck("parse comment between tokens", parsesTo("3 \"three\" + \"plus\" 4", "(+ 3 4)"))
unitCheck("syntax error: unclosed block", syntaxErrorAt("x := [:a | a + 1", 1, 17, "expected ']'"))
unitCheck("syntax error: unclosed paren on line 2", syntaxErrorAt("a := 1.\nb := (3 + 4", 2, 12, "expected ')'"))
unitCheck("syntax error: missing argument", syntaxErrorAt("3 +", 1, 4, "expected expression"))
unitCheck("syntax error: unterminated string", syntaxErrorAt("x := 'abc", 1, 6, "unterminated string"))
unitCheck("syntax error: assignment to self", syntaxErrorAt("self := 3", 1, 1, "cannot assign"))
unitCheck("syntax error: bad dictionary element", syntaxErrorAt("#{1. 2}", 1, 3, "key -> value"))
unitCheck("syntax error: missing period", syntaxErrorAt("a := 1\nb := 2", 2, 3, "expected '.'"))
unitCheck("syntax error: unterminated comment column", syntaxErrorAt("1 +\n  \"oops", 2, 3, "unterminated comment"))
unitCheck("compile resolves temps and inlines", compilesTo("[:x | | t | t := x. x > 0 ifTrue: [t]] value: 1",
                                                         "(value: (block (x) (t) (:= t@0.1 x@0.0) (!ifTrue: (> x@0.0 0) (block () () t@0.1))) 1)"))
unitCheck("compile nested block depth", compilesTo("[:x | [:y | x + y]]", "(block (x) () (block (y) () (+ x@1.0 y@0.0)))"))
unitCheck("compile to:do: hoists loop variable", compilesTo("1 to: 3 do: [:i | i]", "(!to:do: 1 3 (block (i) () i@0.0))"))
unitCheck("compile non-literal block argument is not inlined", compilesTo("x ifTrue: y", "(ifTrue: x y)"))
unitCheck("parse class definition", parsesTo("""
Object subclass: Foo [
    "The comment."
    | a b |
    <protocol: NSCopying>
    Shared := 3.
    unary [ ^ a ]
    + other [ ^ b ]
    at: i put: v [ <types: 'v@:q@'> | t | t := v ]
    Foo class >> make [ ^ self new ]
]
x := 1.
Foo extend [ more [ ] ]
Foo class extend [ cls [ ^ 1 ] ]
""", "(class Foo < Object (comment 'The comment.') (slots a b) (protocols NSCopying) (classvar Shared 3) (-unary (^ a)) (-+ (other) (^ b)) (-at:put: (i v) <types: v@:q@> (temps t) (:= t v)) (+make (^ (new self)))) (:= x 1) (extend Foo (-more)) (extend Foo class (+cls (^ 1)))"))
unitCheck("syntax error: unclosed class body", syntaxErrorAt("Object subclass: Foo [\n  bar [ ^ 1 ]\n", 3, 1, "to close the definition of Foo"))
unitCheck("syntax error: method without body", syntaxErrorAt("Object subclass: Foo [\n  bar ^ 1\n]", 2, 7, "expected '['"))
unitCheck("syntax error: statement after class without period is fine; missing period between statements is not", syntaxErrorAt("Foo extend [ ]\nx := 1\ny := 2", 3, 3, "expected '.'"))
unitCheck("compile assignment to argument is an error", {
    do { _ = try STDebug.compile("[:x | x := 1]") } catch let e as STSyntaxError { return (e.effectiveMessageText.contains("argument"), e.effectiveMessageText) }
    return (false, "no error")
})
runAPIMetadataChecks()

// MARK: - golden tests

func unescape(_ s: String) -> String {
    s.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\t", with: "\t")
}

func runGolden(_ path: String) {
    let name = (path as NSString).lastPathComponent
    if let f = filter, !name.contains(f), !"golden".contains(f) { return }
    switch goldenProblems(path) {
    case .failure(let f): golden.fail(name, f.why)
    case .success(let (problems, checks)):
        if problems.isEmpty { golden.pass(name, "(\(checks) checks)") } else { golden.fail(name, problems.joined(separator: "\n")) }
    }
}

struct GoldenFailure: Error { let why: String }

/// Runs a golden file; answers the problems found and the number of checks. `debugger` is attached if given.
func goldenProblems(_ path: String, debugger: STDebugDelegate? = nil) -> Result<([String], Int), GoldenFailure> {
    let name = (path as NSString).lastPathComponent
    guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return .failure(GoldenFailure(why: "cannot read file")) }
    let interp = STInterpreter()
    interp.debugDelegate = debugger
    var transcript = ""
    var handled: [String] = []
    interp.transcriptOutput = { transcript += $0 }
    interp.errorHandler = { handled.append($0.fullDescription) }
    interp.warningHandler = { handled.append("warning: " + $0) }
    interp.currentDirectory = (path as NSString).deletingLastPathComponent
    let unitCode: CompiledUnit
    do { unitCode = try interp.compile(text, name: name) } catch let e as STError {
        return .failure(GoldenFailure(why: "does not compile: " + e.fullDescription))
    } catch { return .failure(GoldenFailure(why: "does not compile: \(error)")) }
    var problems: [String] = []
    var checks = 0
    let stmts = unitCode.statements
    for (i, s) in stmts.enumerated() {
        let next = i + 1 < stmts.count ? stmts[i + 1].start : Int.max
        let exps = unitCode.comments.filter { $0.start >= s.end && $0.start < next }
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.hasPrefix("=>") }
        transcript = ""
        handled = []
        var value: AnyObject? = nil
        var err: STError? = nil
        do { value = try interp.run(s) } catch let e as STError { err = e } catch { err = nil; problems.append("non-STError thrown: \(error)") }
        let (line, _) = unitCode.source.lineColumn(s.start)
        let shown = err.map { "error " + $0.fullDescription } ?? interp.printString(value)
        var valueChecked = false
        for e in exps {
            checks += 1
            var body = String(e.dropFirst(2))
            var contains = false
            if body.hasPrefix("~") { contains = true; body.removeFirst() }
            body = body.trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("error:") {
                valueChecked = true
                let want = body.dropFirst(6).trimmingCharacters(in: .whitespaces)
                if err == nil || !err!.fullDescription.contains(want) { problems.append("line \(line): expected error containing '\(want)', got \(shown)") }
            } else if body.hasPrefix("out:") {
                let want = unescape(body.dropFirst(4).trimmingCharacters(in: .whitespaces))
                if transcript != want { problems.append("line \(line): expected output '\(want)', got '\(transcript)'") }
            } else if body.hasPrefix("handled:") {
                let want = body.dropFirst(8).trimmingCharacters(in: .whitespaces)
                if !handled.contains(where: { $0.contains(want) }) { problems.append("line \(line): expected a callback error containing '\(want)', got \(handled)") }
            } else {
                valueChecked = true
                if let e = err { problems.append("line \(line): expected \(body), got error \(e.report)") }
                else if contains ? !shown.contains(body) : shown != body { problems.append("line \(line): expected \(contains ? "~" : "")\(body), got \(shown)") }
            }
        }
        if !valueChecked, let e = err { problems.append("line \(line): unexpected error \(e.report)") }
    }
    return .success((problems, checks))
}

let root = FileManager.default.currentDirectoryPath
let goldenDir = (root as NSString).appendingPathComponent("Tests/golden")
let files = ((try? FileManager.default.contentsOfDirectory(atPath: goldenDir)) ?? []).filter { $0.hasSuffix(".st") }.sorted()
if CommandLine.arguments.contains("--debugger-golden") { runDebuggerGoldenMode() }
if files.isEmpty { golden.fail("golden", "no golden files found in \(goldenDir)") }
for f in files { runGolden((goldenDir as NSString).appendingPathComponent(f)) }

// MARK: - runner checks (criteria 11 and 12)

func runnerCheck(_ name: String, _ body: () throws -> (Bool, String)) {
    if let f = filter, !name.contains(f), !"runner".contains(f) { return }
    do {
        let (ok, detail) = try body()
        ok ? runner.pass("runner: " + name, detail) : runner.fail("runner: " + name, detail)
    } catch let e as STError {
        runner.fail("runner: " + name, "unexpected error: " + e.report)
    } catch {
        runner.fail("runner: " + name, "unexpected error: \(error)")
    }
}

func evalString(_ interp: STInterpreter, _ src: String) -> String {
    do { return interp.printString(try interp.evaluate(src, name: "runner")) } catch let e as STError { return "error " + e.fullDescription } catch { return "error \(error)" }
}

func milliseconds(_ body: () throws -> Void) rethrows -> Double {
    let t0 = DispatchTime.now().uptimeNanoseconds
    try body()
    return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
}

// 11a: every fast-path signature gives the same result through the general libffi path.
let fastPathCases = [
    "NSObject new isKindOfClass: NSObject",                 // B@:#  (general) / new = @@: (+1)
    "'abc' uppercaseString",                                // @@:
    "'a' stringByAppendingString: 'b'",                     // @@:@
    "(NSMutableDictionary new) setObject: 1 forKey: 'k'; objectForKey: 'k'",
    "#(10 20 30) objectAtIndex: 1",                         // @@:Q
    "#(10 20 30) objectAtIndex: 7",                         // exception on both paths
    "(NSMutableArray new) removeAllObjects",                // v@:
    "| a | a := NSMutableArray new. a addObject: 5. a",     // v@:@
    "'hello' isAbsolutePath",                               // B@:
    "'42' integerValue",                                    // q@:
    "#(1 2 3) count",                                       // Q@:
    "'3.25' doubleValue",                                   // d@:
    "'abc' copy",                                           // +1 family
    "'abc' mutableCopy",                                    // +1 family
    "(NSString alloc) initWithString: 'init family'",       // init consumes receiver
    "NSArray class",                                        // #@: via @@: path
    "NSString stringWithString: nil",                       // exception with nil argument
    "'x' isEqual: 'x'",
]
runnerCheck("11 fast path == general path (\(fastPathCases.count) cases)") {
    var diffs: [String] = []
    let fast = STInterpreter(), general = STInterpreter()
    general.bridge.fastPathEnabled = false
    for c in fastPathCases {
        let a = evalString(fast, c), b = evalString(general, c)
        if a != b { diffs.append("\(c): fast=\(a) general=\(b)") }
    }
    let usedFast = fast.bridge.fastPathCalls > 0 && general.bridge.fastPathCalls == 0
    if !usedFast { diffs.append("fast path not exercised (fast=\(fast.bridge.fastPathCalls), general=\(general.bridge.fastPathCalls))") }
    return (diffs.isEmpty, diffs.isEmpty ? "fast-path calls: \(fast.bridge.fastPathCalls), general-path calls when disabled: \(general.bridge.generalPathCalls)" : diffs.joined(separator: "\n"))
}

var perfNumbers: [String] = []
func perfCheck(_ name: String, _ src: String, fastPath: Bool = true, limitMs: Double = 1000) {
    runnerCheck("11 \(name)") {
        let interp = STInterpreter()
        interp.bridge.fastPathEnabled = fastPath
        let unitCode = try interp.compile(src, name: "perf")
        var result = ""
        let ms = try milliseconds { for s in unitCode.statements { result = interp.printString(try interp.run(s)) } }
        let line = String(format: "%.1f ms (limit %.0f ms), result %@", ms, limitMs, result)
        perfNumbers.append("\(name): \(line)")
        return (ms < limitMs, line)
    }
}
perfCheck("100k ObjC sends (fast path)", "| a n | a := NSMutableArray new. n := 0. 1 to: 100000 do: [:i | n := n + a count]. n")
perfCheck("100k ObjC sends (general path)", "| a n | a := NSMutableArray new. n := 0. 1 to: 100000 do: [:i | n := n + a count]. n", fastPath: false)
perfCheck("100k ObjC sends with argument (fast path)", "| a | a := NSMutableArray new. 1 to: 100000 do: [:i | a addObject: i]. a count")
perfCheck("100k block sends", "| b s | b := [:x | x + 1]. s := 0. 1 to: 100000 do: [:i | s := b value: s]. s")

// 12: one million allocations must not grow memory.
runnerCheck("12 1M allocations keep memory flat") {
    let interp = STInterpreter()
    let src = """
    | samples |
    samples := OrderedSamples.
    1 to: 100000 do: [:i | NSObject new. NSString stringWithFormat: '%d' with: i. {i. i}].
    samples := NSMutableArray new.
    samples add: sys physFootprint.
    1 to: 4 do: [:k |
        1 to: 250000 do: [:i | NSObject new. NSString stringWithFormat: '%d' with: i. {i. i}. NSMutableArray new].
        samples add: sys physFootprint].
    samples
    """.replacingOccurrences(of: "samples := OrderedSamples.\n", with: "")
    var samples: [Int64] = []
    let ms = try milliseconds {
        let v = try interp.evaluate(src, name: "memory")
        if let arr = v as? NSArray { samples = arr.compactMap { ($0 as? NSNumber)?.int64Value } }
    }
    guard samples.count == 5 else { return (false, "bad samples \(samples)") }
    let growth = samples.last! - samples.first!
    let maxStep = zip(samples, samples.dropFirst()).map { $1 - $0 }.max()!
    let mb = { (b: Int64) in String(format: "%.2f MB", Double(b) / 1048576) }
    let detail = "footprint samples: " + samples.map(mb).joined(separator: ", ") + "; growth over 1M iterations \(mb(growth)); " + String(format: "%.0f ms", ms)
    perfNumbers.append("12 memory: " + detail)
    return (growth < 8 * 1048576 && maxStep < 4 * 1048576, detail)
}

// Control for 12: the measurement must detect real growth (objects kept alive in an array).
runnerCheck("12 control: retained objects are detected") {
    let interp = STInterpreter()
    let v = try interp.evaluate("""
    | keep before after |
    keep := NSMutableArray new.
    before := sys physFootprint.
    1 to: 300000 do: [:i | keep add: (NSString stringWithFormat: 'retained string number %d' with: i)].
    after := sys physFootprint.
    after - before
    """, name: "memory-control")
    let grew = (v as? NSNumber)?.int64Value ?? 0
    let detail = String(format: "footprint grew by %.2f MB while keeping 300k strings", Double(grew) / 1048576)
    perfNumbers.append("12 control: " + detail)
    return (grew > 8 * 1048576, detail)
}

// Review finding 2 (Stage 1): caught ObjC exceptions / NSError conversions must not leak per iteration.
// The first ~1k exceptions grow the footprint once (runtime unwinding caches); after a warm-up it must stay flat.
func footprintGrowth(_ src: String, warmup: Int, iterations: Int) throws -> (Double, Double) {
    let interp = STInterpreter()
    let v = try interp.evaluate("""
    | body before mid after |
    body := [:n | 1 to: n do: [:i | \(src)]].
    body value: \(warmup).
    before := sys physFootprint.
    body value: \(iterations / 2).
    mid := sys physFootprint.
    body value: \(iterations / 2).
    after := sys physFootprint.
    {mid - before. after - mid}
    """, name: "leak")
    let a = (v as? NSArray)?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
    guard a.count == 2 else { throw NSError(domain: "leak", code: 1) }
    return (a[0] / 1048576, a[1] / 1048576)
}
runnerCheck("leak: 200k caught ObjC exceptions keep memory flat after warm-up") {
    let (g1, g2) = try footprintGrowth("[#() objectAtIndex: 5] on: Error do: [:e | e messageText size]", warmup: 20000, iterations: 200000)
    let detail = String(format: "growth %.2f MB over first 100k, %.2f MB over next 100k", g1, g2)
    perfNumbers.append("leak exceptions: " + detail)
    return (g1 + g2 < 1.0, detail)
}
runnerCheck("leak: 100k NSError conversions keep memory flat after warm-up") {
    let (g1, g2) = try footprintGrowth("[NSString stringWithContentsOfFile: '/nonexistent/x' encoding: 4 error: nil] on: Error do: [:e | e messageText size]", warmup: 10000, iterations: 100000)
    let detail = String(format: "growth %.2f MB over first 50k, %.2f MB over next 50k", g1, g2)
    perfNumbers.append("leak NSError: " + detail)
    return (g1 + g2 < 1.0, detail)
}
runnerCheck("leak control: the same measurement detects caught errors that are kept alive") {
    let (g1, g2) = try footprintGrowth("[#() objectAtIndex: 5] on: Error do: [:e | (Smalltalk at: #Keep ifAbsent: [Smalltalk at: #Keep put: NSMutableArray new]) add: e]", warmup: 1000, iterations: 20000)
    let detail = String(format: "growth %.2f MB + %.2f MB while keeping 20k caught errors", g1, g2)
    perfNumbers.append("leak control: " + detail)
    return (g1 + g2 > 5.0, detail)
}
runnerCheck("leak: caught errors, NSException and NSError are deallocated") {
    let interp = STInterpreter()
    weak var wErr: STError?, wExc: NSException?, wErr2: STError?, wNSErr: NSError?
    var seen = 0
    autoreleasepool {
        do { _ = try interp.evaluate("#() objectAtIndex: 5") } catch let e as STError {
            wErr = e; wExc = e.exception; seen += (e.exception != nil ? 1 : 0)
        } catch {}
        do { _ = try interp.evaluate("NSString stringWithContentsOfFile: '/nonexistent/x' encoding: 4 error: nil") } catch let e as STError {
            wErr2 = e; wNSErr = e.nsError; seen += (e.nsError != nil ? 1 : 0)
        } catch {}
        _ = try? interp.evaluate("[#() objectAtIndex: 5] on: Error do: [:e | e]. nil")
    }
    var alive: [String] = []
    autoreleasepool {
        if wErr != nil { alive.append("STError") }
        if wExc != nil { alive.append("NSException") }
        if wErr2 != nil { alive.append("STError(NSError)") }
        if wNSErr != nil { alive.append("NSError") }
    }
    if seen != 2 { return (false, "errors were not produced as expected (\(seen)/2)") }
    return (alive.isEmpty, alive.isEmpty ? "STError, NSException, NSError all released" : "still alive: \(alive.joined(separator: ", "))")
}
runnerCheck("highlighter classifies tokens and tolerates broken input") {
    let text = "\"c\" x := #sym , 'str' , 42 , $a at: self. ^ 'unterminated"
    let kinds = STHighlighter.spans(text).map { "\($0.kind)@\($0.location)+\($0.length)" }
    let want = ["comment@0+3", "assignment@6+2", "symbol@9+4", "string@16+5", "number@24+2", "character@29+2", "keyword@32+3", "pseudoVariable@36+4", "returnCaret@42+1", "string@44+13"]
    return (kinds == want, "got \(kinds)")
}

// MARK: - Stage 3 runner checks

func tempDir(_ name: String) -> String {
    let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-test-\(name)-\(ProcessInfo.processInfo.processIdentifier)")
    try? FileManager.default.removeItem(atPath: d)
    try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
    return d
}
func write(_ dir: String, _ file: String, _ text: String) {
    let p = (dir as NSString).appendingPathComponent(file)
    try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try? text.write(toFile: p, atomically: true, encoding: .utf8)
}

runnerCheck("stage3 speed: 100k Smalltalk-to-Smalltalk sends") {
    let interp = STInterpreter()
    try interp.evaluate("NSObject subclass: RSpeed [ | n | init [ super init. n := 0. ^ self ] step [ n := n + 1 ] n [ ^ n ] ]")
    let unitCode = try interp.compile("| o | o := RSpeed new. 1 to: 100000 do: [:i | o step]. o n", name: "perf")
    var result = ""
    let ms = try milliseconds { for s in unitCode.statements { result = interp.printString(try interp.run(s)) } }
    let unitCode2 = try interp.compile("NSObject subclass: RFib [ fib: k [ k < 2 ifTrue: [^ k]. ^ (self fib: k - 1) + (self fib: k - 2) ] ]. RFib new fib: 22", name: "perf")
    var fib = ""
    let ms2 = try milliseconds { for s in unitCode2.statements { fib = interp.printString(try interp.run(s)) } }
    let line = String(format: "100k sends of a slot-updating method: %.1f ms (result %@); fib: 22 (57k recursive sends): %.1f ms (result %@)", ms, result, ms2, fib)
    perfNumbers.append("stage3 speed: " + line)
    return (ms < 1000 && result == "100000" && fib == "17711", line)
}

runnerCheck("stage3 memory: 200k instances created and dropped keep the footprint flat") {
    let interp = STInterpreter()
    try interp.evaluate("""
    NSObject subclass: RMem [
        | a b |
        <protocol: NSCopying>
        init [ super init. a := NSMutableArray new. b := 'payload' , 'x'. ^ self ]
        a [ ^ a ]
        copyWithZone: z [ ^ RMem new ]
    ]
    """)
    let v = try interp.evaluate("""
    | body before mid after |
    body := [:n | 1 to: n do: [:i | RMem new. RMem alloc init a. RMem new copy. (RMem new) a add: i]].
    body value: 20000.
    before := sys physFootprint.
    body value: 50000.
    mid := sys physFootprint.
    body value: 50000.
    after := sys physFootprint.
    {mid - before. after - mid}
    """, name: "mem")
    let a = (v as? NSArray)?.compactMap { ($0 as? NSNumber)?.doubleValue } ?? []
    guard a.count == 2 else { return (false, "bad result") }
    let detail = String(format: "4 objects per iteration (new / alloc init / new copy): growth %.2f MB over first 50k iterations, %.2f MB over next 50k", a[0] / 1048576, a[1] / 1048576)
    perfNumbers.append("stage3 memory: " + detail)
    return ((a[0] + a[1]) / 1048576 < 2.0, detail)
}

runnerCheck("stage3 memory: instances are deallocated (weak references become nil)") {
    let interp = STInterpreter()
    try interp.evaluate("""
    NSObject subclass: RWeak [
        | peer |
        <protocol: NSCopying>
        init [ super init. peer := NSObject new. ^ self ]
        peer [ ^ peer ]
        copyWithZone: z [ ^ RWeak new ]
        RWeak class >> make [ ^ self new ]
    ]
    """)
    weak var w1: AnyObject?, w2: AnyObject?, w3: AnyObject?, w4: AnyObject?, wPeer: AnyObject?
    autoreleasepool {
        let o1 = try? interp.evaluate("RWeak new")
        let o2 = try? interp.evaluate("RWeak alloc init")
        let o3 = try? interp.evaluate("RWeak new copy")
        let o4 = try? interp.evaluate("RWeak make")
        w1 = o1 ?? nil; w2 = o2 ?? nil; w3 = o3 ?? nil; w4 = o4 ?? nil
        wPeer = (o1 ?? nil).flatMap { try? interp.send($0, "peer", []) } ?? nil
    }
    var alive: [String] = []
    autoreleasepool {
        if w1 != nil { alive.append("new") }
        if w2 != nil { alive.append("alloc init") }
        if w3 != nil { alive.append("copy") }
        if w4 != nil { alive.append("class-side make") }
        if wPeer != nil { alive.append("slot value") }
    }
    return (alive.isEmpty, alive.isEmpty ? "instances made by new, alloc init, copy and a class method, and their slot values, were all released" : "still alive: \(alive.joined(separator: ", "))")
}

runnerCheck("stage3 fileInDirectory: dependency order, main.st last, syntax errors with file/line/column") {
    let d = tempDir("dir")
    write(d, "a/AAChild.st", "RDirBase subclass: RDirChild [ who [ ^ 'child of ' , super who ] ]\nLog add: 'AAChild'.\n")
    write(d, "b/RDirBase.st", "NSObject subclass: RDirBase [ who [ ^ 'base' ] ]\nLog add: 'RDirBase'.\n")
    write(d, "main.st", "Log add: 'main'.\nRDirChild new who\n")
    write(d, "0-first.st", "Log := NSMutableArray new.\nLog add: 'first'.\n")
    let interp = STInterpreter()
    let v = try interp.fileInDirectory(d)
    let log = interp.printString(try interp.evaluate("Log"))
    var problems: [String] = []
    if interp.printString(v) != "'child of base'" { problems.append("main.st value \(interp.printString(v))") }
    if log != "#('first' 'RDirBase' 'AAChild' 'main')" { problems.append("order \(log)") }
    // Missing superclass: the error names it.
    let d2 = tempDir("dir2")
    write(d2, "X.st", "RNoSuchBase subclass: RXOrphan [ ]\n")
    write(d2, "Y.st", "NSObject subclass: RYFine [ ]\n")
    do { _ = try STInterpreter().fileInDirectory(d2); problems.append("no error for a missing superclass") } catch let e as STError {
        if !e.fullDescription.contains("RNoSuchBase") || !e.fullDescription.contains("X.st") { problems.append("missing-class error: \(e.fullDescription)") }
    }
    // Syntax error: file, line and column.
    let d3 = tempDir("dir3")
    write(d3, "Broken.st", "NSObject subclass: RBroken [\n    ok [ ^ 1 ]\n    bad [ ^ 1 + ]\n]\n")
    do { _ = try STInterpreter().fileIn((d3 as NSString).appendingPathComponent("Broken.st")); problems.append("no syntax error") } catch let e as STSyntaxError {
        if !(e.line == 3 && e.column == 17 && (e.file ?? "").hasSuffix("Broken.st") && e.fullDescription.contains("Broken.st line 3, column 17")) {
            problems.append("syntax error: \(e.fullDescription) file=\(e.file ?? "nil")")
        }
    }
    return (problems.isEmpty, problems.isEmpty ? "load order \(log); errors name the file, line and column" : problems.joined(separator: "; "))
}

runnerCheck("stage3 STProject: reload changes behaviour; a broken reload keeps the old definitions") {
    let d = tempDir("project")
    write(d, "Greeter.st", "NSObject subclass: RGreeter [ greet [ ^ 'hello' ] ]\nTranscript show: 'top-level ran'.\n")
    write(d, "Ext.st", "NSValueTransformer class extend [ allowsReverseTransformation [ ^ false ] ]\n")
    let interp = STInterpreter()
    var transcript = ""
    var handled: [String] = []
    interp.transcriptOutput = { transcript += $0 }
    interp.errorHandler = { handled.append($0.fullDescription) }
    interp.warningHandler = { _ in }
    let project = STProject(root: d, interpreter: interp)
    let errors = project.load()
    var problems: [String] = []
    if !errors.isEmpty { problems.append("load errors \(errors.map { $0.fullDescription })") }
    try interp.evaluate("g := RGreeter new")
    func ev(_ s: String) -> String { evalString(interp, s) }
    if ev("g greet") != "'hello'" { problems.append("before: \(ev("g greet"))") }
    if ev("NSValueTransformer allowsReverseTransformation") != "false" { problems.append("extension not applied") }
    transcript = ""
    write(d, "Greeter.st", "NSObject subclass: RGreeter [ greet [ ^ 'bonjour' ] extra [ ^ 1 ] ]\nTranscript show: 'top-level ran'.\n")
    if let e = project.reload((d as NSString).appendingPathComponent("Greeter.st")) { problems.append("reload error \(e.fullDescription)") }
    if ev("g greet") != "'bonjour'" { problems.append("after reload: \(ev("g greet"))") }
    if transcript.contains("top-level ran") || !transcript.contains("1 top-level statement not re-run") { problems.append("transcript '\(transcript)'") }
    write(d, "Greeter.st", "NSObject subclass: RGreeter [ greet [ ^ 'broken' + ] ]\n")
    handled = []
    let e = project.reload((d as NSString).appendingPathComponent("Greeter.st"))
    if e == nil || !(e!.fullDescription.contains("Greeter.st line 1")) { problems.append("broken reload error: \(e?.fullDescription ?? "none")") }
    if handled.isEmpty { problems.append("error handler not called") }
    if ev("g greet") != "'bonjour'" || ev("g extra") != "1" { problems.append("old definitions lost: \(ev("g greet"))") }
    // An extension that replaced an ObjC method is restored when the file no longer defines it.
    write(d, "Ext.st", "NSString extend [ rUnrelated [ ^ 1 ] ]\n")
    project.reload((d as NSString).appendingPathComponent("Ext.st"))
    if ev("NSValueTransformer allowsReverseTransformation") != "true" { problems.append("original method not restored") }
    // Two blocks for the same class in one file: the later block keeps the methods of the earlier one.
    let ext = (d as NSString).appendingPathComponent("Ext.st")
    write(d, "Ext.st", "NSString extend [ rOne [ ^ 1 ] rTwo [ ^ 2 ] ]\nNSString class extend [ rThree [ ^ 3 ] ]\n")
    project.reload(ext)
    if ev("'a' rOne + 'a' rTwo + NSString rThree") != "6" { problems.append("two blocks: \(ev("'a' rOne + 'a' rTwo + NSString rThree"))") }
    // ...and what the file no longer defines still goes away.
    write(d, "Ext.st", "NSString extend [ rOne [ ^ 1 ] ]\nNSString class extend [ rThree [ ^ 3 ] ]\n")
    project.reload(ext)
    if ev("'a' rOne + NSString rThree") != "4" || !ev("'a' rTwo").contains("does not understand") { problems.append("after removing rTwo: \(ev("'a' rTwo"))") }
    return (problems.isEmpty, problems.isEmpty ? "reload applied, top-level statements skipped, broken file kept the old class, removed extension restored the ObjC method" : problems.joined(separator: "; "))
}

runCollisionChecks()   // CollisionChecks.swift (stage 7: name collisions between the files of a project)
runPackageModelChecks()   // PackageModelChecks.swift and the two below (stage 7, step 2: packages)
runPackageFetchChecks()
runPackageLoadChecks()
runPackageUIChecks()   // PackageUIChecks.swift (stage 7, step 3)

runnerCheck("example 11_DateKit: a library folder inside a project loads before main.st; output as printed in the book") {
    let interp = STInterpreter()
    var transcript = "", warnings: [String] = []
    interp.transcriptOutput = { transcript += $0 }
    interp.warningHandler = { warnings.append($0) }
    try interp.fileInDirectory((root as NSString).appendingPathComponent("Examples/11_DateKit"))
    // The last line prints today's date; the others do not depend on the day or the time zone.
    let lines = transcript.split(separator: "\n").map(String.init)
    let expected = ["2026-12-25 Friday", "#(2026 12 25 6)", "2027/01/04", "Feb 28, 2026", "358", "true"]
    var problems: [String] = []
    if Array(lines.prefix(expected.count)) != expected { problems.append("output \(lines)") }
    if lines.count != expected.count + 1 || !(lines.last ?? "").hasPrefix("today: ") { problems.append("last line \(lines.last ?? "none")") }
    if !warnings.isEmpty { problems.append("warnings \(warnings)") }
    return (problems.isEmpty, problems.isEmpty ? "6 fixed lines and today's line, no warnings" : problems.joined(separator: "; "))
}

runnerCheck("stage3 reflection: source file, method sources and ranges, slots, protocols, comment") {
    let d = tempDir("reflect")
    let text = "NSObject subclass: RReflect [\n    \"Reflected class.\"\n    | a b |\n    <protocol: NSCopying>\n    first [ ^ a ]\n    second: x [\n        b := x\n    ]\n    copyWithZone: z [ ^ self ]\n]\n"
    write(d, "RReflect.st", text)
    let interp = STInterpreter()
    try interp.fileIn((d as NSString).appendingPathComponent("RReflect.st"))
    guard let cls = NSClassFromString("RReflect"), let info = STClassRegistry.shared.info(cls) else { return (false, "no class info") }
    var problems: [String] = []
    if !(info.sourcePath ?? "").hasSuffix("RReflect.st") { problems.append("sourcePath \(info.sourcePath ?? "nil")") }
    if info.allSlotNames != ["a", "b"] { problems.append("slots \(info.allSlotNames)") }
    if info.protocols != ["NSCopying"] { problems.append("protocols \(info.protocols)") }
    if info.comment != "Reflected class." { problems.append("comment \(info.comment ?? "nil")") }
    if let m = info.method("second:") {
        if m.sourceText != "second: x [\n        b := x\n    ]" { problems.append("source '\(m.sourceText)'") }
        if m.line != 6 { problems.append("line \(m.line)") }
        let r = m.utf16Range
        if (text as NSString).substring(with: r) != m.sourceText { problems.append("range \(r)") }
        if m.types != "@@:@" { problems.append("types \(m.types)") }
    } else { problems.append("no method second:") }
    if info.methods.map({ $0.selector }) != ["copyWithZone:", "first", "second:"] { problems.append("methods \(info.methods.map { $0.selector })") }
    return (problems.isEmpty, problems.isEmpty ? "file, 3 methods with source/line/range/types, slots, protocol, comment" : problems.joined(separator: "; "))
}

runnerCheck("stage3 interrupt: requestInterrupt() stops an infinite loop; ensure: runs; on: Error do: does not catch it") {
    let interp = STInterpreter()
    try interp.evaluate("NSObject subclass: RSpin [ spin: log [ [[true] whileTrue: [log size]] ensure: [log add: #ensured] ] ]")
    try interp.evaluate("log := NSMutableArray new")
    let t0 = DispatchTime.now().uptimeNanoseconds
    Thread.detachNewThread { Thread.sleep(forTimeInterval: 0.3); interp.requestInterrupt() }
    var caught = "nothing"
    do { _ = try interp.evaluate("[RSpin new spin: log] on: Error do: [:e | #swallowed]") ; caught = "returned normally" } catch let e as STInterrupted {
        caught = e.fullDescription
    } catch let e as STError { caught = "other error " + e.fullDescription }
    let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    let log = evalString(interp, "log")
    // The next evaluation is not affected by the old request.
    let after = evalString(interp, "3 + 4")
    let ok = caught.hasPrefix("Interrupted") && log == "#(#ensured)" && after == "7" && ms < 2000
    let detail = String(format: "stopped after %.0f ms (requested at 300 ms): %@; log %@; next evaluation %@", ms, caught, log, after)
    perfNumbers.append("stage3 interrupt: " + detail)
    return (ok, detail)
}

runnerCheck("highlighter understands class syntax") {
    let text = "NSObject subclass: Foo [\n  | a |\n  <protocol: NSCopying>\n  bar: x [ <types: 'v@:@'> a := x ]\n  Foo class >> make [ ^ self new ]\n]\nFoo extend [ baz [ ^ 1 ] ]\n"
    let ns = text as NSString
    let spans = STHighlighter.spans(text).filter { [.classDefinition, .methodSelector, .pragma].contains($0.kind) }
        .map { "\($0.kind):" + ns.substring(with: NSRange(location: $0.location, length: $0.length)) }
    let want = ["classDefinition:Foo", "pragma:<protocol: NSCopying>", "methodSelector:bar:", "pragma:<types: 'v@:@'>", "methodSelector:make", "classDefinition:Foo", "methodSelector:baz"]
    return (spans == want, "got \(spans)")
}

// MARK: - editor support (EditorChecks.swift)

runEditorChecks()

// MARK: - debugger (DebuggerChecks.swift)

runDebuggerChecks()
runDebuggerAudit()   // DebuggerAudit.swift (independent audit; failing tests named "audit …" demonstrate bugs)

// MARK: - summary

let total = unit.passed + unit.failed + golden.passed + golden.failed + runner.passed + runner.failed
let failedTotal = unit.failed + golden.failed + runner.failed
out("")
for p in perfNumbers { out("measure: " + p) }
if failedTotal > 0 { out("failed: " + (unit.failures + golden.failures + runner.failures).joined(separator: ", ")) }
out("stalk-test: \(total - failedTotal) passed, \(failedTotal) failed (unit \(unit.passed)/\(unit.passed + unit.failed), golden files \(golden.passed)/\(golden.passed + golden.failed), runner \(runner.passed)/\(runner.passed + runner.failed))")
exit(failedTotal == 0 ? 0 : 1)
