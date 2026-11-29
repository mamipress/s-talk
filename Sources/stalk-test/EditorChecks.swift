import Foundation
import STalkCore

// Checks of the editor support in STalkCore: incremental highlighting, scope analysis, tolerant tokens.

/// Small deterministic generator (the checks must be reproducible).
struct TestRandom {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state >> 33
    }
    mutating func below(_ n: Int) -> Int { n <= 0 ? 0 : Int(next() % UInt64(n)) }
}

/// The colour of each UTF-16 unit after applying spans in order (0 = none).
func resolvedKinds(_ spans: [STHighlightSpan], length: Int) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: length)
    let kinds = STHighlightKind.allCases
    for s in spans {
        let k = UInt8(kinds.firstIndex(of: s.kind)! + 1)
        for i in min(length, max(0, s.location))..<min(length, max(0, s.location + s.length)) { out[i] = k }
    }
    return out
}

func editorSampleSource() -> String {
    """
    "A sample with every kind of token."
    NSObject subclass: Counter [
        | count step |
        <protocol: NSCopying>
        Shared := nil.
        init [ super init. count := 0. step := 1. ^ self ]
        increment [ <types: 'v@:'> count := count + step. ^ count ]
        add: n to: m [ | t | t := n + m. ^ t * 16r1F - 2.5e-3 ]
        Counter class >> make [ ^ self new ]
        + other [ ^ count + other count ]
    ]
    Counter extend [ reset [ count := 0 ] ]
    Counter class extend [ zero [ ^ self new ] ]
    c := Counter new. c increment; increment.
    d := #{ #a -> 1. 'b' -> $c }. a := #(1 2 #foo 'str') , { 3. 4 }.
    (a collect: [:x | x printString]) do: [:s | Transcript showCr: s , ' — 日本語 😀'].
    b := #[1 2 3]. x := a at: 0 ifAbsent: [nil]. ^ x -3 abs

    """
}

func runEditorChecks() {
    runnerCheck("incremental highlighting equals the full pass after random edits") {
        let pieces = ["'", "\"", "[", "]", "(", ")", "{", "}", "#", "$", "<", ">", ">>", "|", " ", "\n", ".", ":", ":=", "^", "-", "3", "16r", "1e",
                      "subclass:", " extend ", " class ", "foo", "Bar", "at: ", "<protocol: X>", "| a b |", "😀", "‹x›", "#(", "#{", "#[", "#'", "''", "self",
                      "x [ ^ 1 ]", "\"c\"", "'s'", "NSObject subclass: Z [", "]\n"]
        var rng = TestRandom(state: 20261127)
        var edits = 0
        for round in 0..<12 {
            let text = NSMutableString(string: round % 3 == 2 ? "" : editorSampleSource())
            let hl = STIncrementalHighlighter()
            hl.reset(text)
            for step in 0..<400 {
                // One edit: insert a piece, delete a range, or replace a range.
                // Some rounds edit mostly near the start (restart at offset 0), with longer deletions.
                var loc = round % 4 == 1 && rng.below(2) == 0 ? rng.below(min(text.length, 40) + 1) : rng.below(text.length + 1)
                var len = rng.below(3) == 0 ? min(text.length - loc, rng.below(rng.below(8) == 0 ? (round % 4 == 1 ? 300 : 60) : 6)) : 0
                // Keep surrogate pairs whole (an editor never splits them).
                let whole = text.rangeOfComposedCharacterSequences(for: NSRange(location: loc, length: len))
                if len > 0 { loc = whole.location; len = whole.length } else { loc = whole.location }
                var ins = rng.below(4) == 0 && len > 0 ? "" : pieces[rng.below(pieces.count)]
                if rng.below(6) == 0 { ins += pieces[rng.below(pieces.count)] }
                text.replaceCharacters(in: NSRange(location: loc, length: len), with: ins)
                let n = (ins as NSString).length
                let damage = hl.edited(text, start: loc, oldEnd: loc + len, newEnd: loc + n)
                edits += 1
                let want = resolvedKinds(STHighlighter.spans(text as String), length: text.length)
                let got = resolvedKinds(hl.allSpans, length: text.length)
                if got != want {
                    let at = zip(got, want).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? -1
                    return (false, "round \(round) step \(step): colours differ at \(at) after replacing \(loc)+\(len) by \(ins.debugDescription); text: \((text as String).debugDescription)")
                }
                // Spans asked for a sub-range must agree with the full list.
                let part = resolvedKinds(hl.spans(in: damage), length: text.length)
                for i in damage.location..<NSMaxRange(damage) where part[i] != want[i] {
                    return (false, "round \(round) step \(step): spans(in: \(damage)) differ at \(i)")
                }
            }
        }
        return (true, "\(edits) edits compared with STHighlighter.spans")
    }

    runnerCheck("incremental highlighting equals the full pass for many short edit sequences") {
        let pieces = ["'", "\"", "[", "]", "#", "$", "<", ">", "|", " ", "\n", ".", ":=", "^", "16r", "subclass:", " extend ", " class ", "foo", "at: ", "x [ ^ 1 ]", "😀", "#(", "‹x›"]
        var edits = 0
        for seed in 1...60 {
            var rng = TestRandom(state: UInt64(seed))
            let text = NSMutableString(string: seed % 2 == 0 ? editorSampleSource() : "\"c\" Foo subclass: Bar [ | a | \"d\" x: y [ <types: 'v@:@'> ^ 1 ] ] \"e\" Bar class extend [ z [ ^ 'q' ] ]\n")
            let hl = STIncrementalHighlighter()
            hl.reset(text)
            for step in 0..<250 {
                let loc = text.length == 0 ? 0 : text.rangeOfComposedCharacterSequence(at: rng.below(text.length)).location
                let len = rng.below(3) == 0 ? text.rangeOfComposedCharacterSequences(for: NSRange(location: loc, length: min(text.length - loc, rng.below(seed % 5 == 0 ? 250 : 6)))).length : 0
                let piece = pieces[rng.below(pieces.count)]
                text.replaceCharacters(in: NSRange(location: loc, length: len), with: piece)
                hl.edited(text, start: loc, oldEnd: loc + len, newEnd: loc + (piece as NSString).length)
                edits += 1
                if resolvedKinds(hl.allSpans, length: text.length) != resolvedKinds(STHighlighter.spans(text as String), length: text.length) {
                    return (false, "seed \(seed) step \(step): replacing \(loc)+\(len) by \(piece.debugDescription); text: \((text as String).debugDescription)")
                }
            }
        }
        return (true, "\(edits) edits")
    }

    runnerCheck("incremental highlighting equals the full pass when each character is deleted and typed again") {
        // More comments behind the code: deleting a quote then swallows class definitions into a comment.
        let text = NSMutableString(string: editorSampleSource() + "\"trailing\" z := 1. \"last\"\n")
        let hl = STIncrementalHighlighter()
        hl.reset(text)
        func same() -> Bool { resolvedKinds(hl.allSpans, length: text.length) == resolvedKinds(STHighlighter.spans(text as String), length: text.length) }
        var p = 0
        var count = 0
        while p < text.length {
            for width in [1, 3] {
                let r = text.rangeOfComposedCharacterSequences(for: NSRange(location: p, length: min(width, text.length - p)))
                let removed = text.substring(with: r)
                text.deleteCharacters(in: r)
                hl.edited(text, start: r.location, oldEnd: NSMaxRange(r), newEnd: r.location)
                if !same() { return (false, "after deleting \(removed.debugDescription) at \(r.location)") }
                text.insert(removed, at: r.location)
                hl.edited(text, start: r.location, oldEnd: r.location, newEnd: NSMaxRange(r))
                if !same() { return (false, "after typing \(removed.debugDescription) again at \(r.location)") }
                count += 2
            }
            p = NSMaxRange(text.rangeOfComposedCharacterSequence(at: p))
        }
        return (true, "\(count) edits")
    }

    runnerCheck("incremental highlighting reports every changed colour in its damage range") {
        var rng = TestRandom(state: 7)
        let pieces = ["'", "\"", "[", "]", " ", "\n", "foo", "x [ ^ 1 ]", "<", ">", "|", "#", "subclass:", "extend"]
        let text = NSMutableString(string: editorSampleSource())
        let hl = STIncrementalHighlighter()
        hl.reset(text)
        for step in 0..<1500 {
            let loc = text.rangeOfComposedCharacterSequence(at: min(rng.below(text.length + 1), max(0, text.length - 1))).location
            let len = rng.below(3) == 0 ? text.rangeOfComposedCharacterSequences(for: NSRange(location: loc, length: min(text.length - loc, rng.below(5)))).length : 0
            let ins = pieces[rng.below(pieces.count)]
            let old = resolvedKinds(hl.allSpans, length: text.length)
            text.replaceCharacters(in: NSRange(location: loc, length: len), with: ins)
            let n = (ins as NSString).length
            let damage = hl.edited(text, start: loc, oldEnd: loc + len, newEnd: loc + n)
            let new = resolvedKinds(hl.allSpans, length: text.length)
            // Outside the damage range the colours must be the old ones (moved with the text).
            for i in 0..<text.length where !(i >= damage.location && i < NSMaxRange(damage)) {
                let o = i < loc ? i : i - n + len
                if o < 0 || o >= old.count || (i >= loc && i < loc + n) || old[o] != new[i] {
                    return (false, "step \(step): colour at \(i) changed outside the damage range \(damage) (edit \(loc)+\(len) -> \(ins.debugDescription))")
                }
            }
        }
        return (true, "1500 edits")
    }

    runnerCheck("incremental highlighting re-lexes only around an edit") {
        var big = ""
        for i in 0..<5000 { big += "    line\(i) := (items at: \(i)) printString , 'text' , #sym. \"note\"\n" }
        let text = NSMutableString(string: "NSObject subclass: Big [\n  run [\n" + big + "  ]\n]\n")
        let hl = STIncrementalHighlighter()
        hl.reset(text)
        let mid = text.length / 2
        text.insert("x", at: mid)
        let d1 = hl.edited(text, start: mid, oldEnd: mid, newEnd: mid + 1)
        text.insert(" \"c\" [ ] ", at: mid)
        let d2 = hl.edited(text, start: mid, oldEnd: mid, newEnd: mid + 9)
        // An opening quote turns the rest of the file into comments and code the other way round: all of it changes.
        text.insert("\"", at: mid)
        let d3 = hl.edited(text, start: mid, oldEnd: mid, newEnd: mid + 1)
        let same = resolvedKinds(hl.allSpans, length: text.length) == resolvedKinds(STHighlighter.spans(text as String), length: text.length)
        let ok = d1.length < 200 && d2.length < 200 && d3.length > text.length / 3 && same
        return (ok, "\(hl.tokenCount) tokens in \(text.length) characters; recoloured: \(d1.length) for a letter, \(d2.length) for a comment and a block, \(d3.length) for an unpaired quote")
    }

    runnerCheck("editor scope finds instance variables, arguments and temporaries") {
        let text = editorSampleSource() + ". | top | top := [:p :q | | inner | p + "
        let tokens = STEditorTokens.scan(text)
        let ns = text as NSString
        func scope(after marker: String) -> STEditorScope { STEditorScope.at(NSMaxRange(ns.range(of: marker)), in: tokens) }
        let m = scope(after: "t := n + ")
        let cls = scope(after: "Counter class >> make [ ^ ")
        let top = STEditorScope.at(ns.length, in: tokens)
        let ok = m.className == "Counter" && m.superclassName == "NSObject" && m.instanceVariables == ["count", "step"] && m.classVariables == ["Shared"]
            && m.arguments == ["n", "m"] && m.temporaries == ["t"] && m.methodSelector == "add:to:" && !m.isClassSide && m.isInMethod
            && m.methods.map { $0.selector } == ["init", "increment", "add:to:", "make", "+"]
            && cls.isClassSide && cls.methodSelector == "make"
            && top.className == nil && top.arguments == ["p", "q"] && top.temporaries == ["top", "inner"]
        return (ok, "method: \(m); class side: \(cls.isClassSide) \(cls.methodSelector ?? "-"); top: \(top.arguments) \(top.temporaries)")
    }

    runnerCheck("editor tokens and primitive introspection") {
        let toks = STEditorTokens.scan("a at: 1 \"c\" 'open")
        let kinds = toks.map { "\($0.kind)\($0.isUnterminated ? "!" : "")@\($0.location)+\($0.length)" }
        let prims = STIntrospection.primitiveSelectors(ofLiteral: .array)
        let ok = kinds == ["identifier@0+1", "keyword@2+3", "number@6+1", "comment@8+3", "string!@12+5"]
            && prims.contains("do:") && prims.contains("collect:") && prims.contains("printString")
            && STIntrospection.primitiveKinds(for: "ifTrue:").contains("Boolean")
            && STIntrospection.allPrimitiveSelectors.contains("timesRepeat:")
        return (ok, "tokens \(kinds); \(prims.count) array primitives; ifTrue: in \(STIntrospection.primitiveKinds(for: "ifTrue:"))")
    }
}
