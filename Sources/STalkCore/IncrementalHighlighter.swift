import Foundation

/// Syntax colouring that follows edits: keeps the tokens of the text and re-lexes only around a change.
/// The spans it answers are the same as `STHighlighter.spans` of the whole text (the selftests compare them).
///
/// How an edit is absorbed:
/// - Lexing restarts at a token that starts at least 3 characters before the edit (the lexer looks at most
///   2 characters past a token) and stops at the first token start behind the edit that the old token list
///   also has: from there on the old tokens are reused, shifted.
/// - The class-syntax pass (class names, method selectors, pragmas) keeps its state (bracket depth, inside a
///   class body) at each step, restarts at a step safely before the first changed token and stops when it
///   reaches a step of the old run with the same state.
/// Offsets are UTF-16 (NSRange units). Not thread-safe; use from one thread.
public final class STIncrementalHighlighter {
    struct Tok {
        var start: Int
        var end: Int
        var kind: TokenKind
        /// Texts the class-syntax pass compares with (see `word(_:)`).
        var word: UInt8
        var isPseudo: Bool
    }
    struct Span: Equatable {
        var kind: STHighlightKind
        var start: Int
        var end: Int
    }

    private var toks: [Tok] = []
    /// State of the class-syntax pass at each of its steps, by token index: depth * 2 + (in class body ? 1 : 0);
    /// -1 for tokens inside a step, -2 for tokens not scanned yet.
    private var steps: [Int32] = []
    private var comments: [Span] = []
    /// Unterminated comment / string / symbol running to the end of the text.
    private var tail: (kind: STHighlightKind, start: Int)?
    private var structural: [Span] = []
    /// Upper bound of how many tokens past its start a class-syntax step has looked at.
    private var maxLook = 4
    private var length = 0

    public init() {}

    public var tokenCount: Int { toks.count }

    private static func word(_ s: String) -> UInt8 {
        switch s {
        case "class": return 1
        case "extend": return 2
        case "subclass:": return 3
        case "<": return 4
        case ">": return 5
        case ">>": return 6
        default: return 0
        }
    }

    // MARK: updating

    /// Lexes the whole text.
    public func reset(_ text: NSString) {
        toks = []; steps = []; comments = []; tail = nil; structural = []; maxLook = 4; length = 0
        _ = edited(text, start: 0, oldEnd: 0, newEnd: text.length)
    }

    /// Absorbs an edit: the old characters `start..<oldEnd` were replaced by the characters `start..<newEnd` of
    /// `text` (the text after the edit). Answers the range whose colours may have changed.
    @discardableResult
    public func edited(_ text: NSString, start editStart: Int, oldEnd: Int, newEnd: Int) -> NSRange {
        let delta = newEnd - oldEnd
        let newLength = text.length
        guard length + delta == newLength, editStart >= 0, oldEnd >= editStart, newEnd >= editStart, newEnd <= newLength else {
            // The caller lost track of an edit: start over.
            reset(text)
            return NSRange(location: 0, length: newLength)
        }
        length = newLength

        // 1. Where lexing restarts: the last token that starts at least 3 characters before the edit.
        var a = lowerBound(toks.count) { toks[$0].start <= editStart - 3 }   // tokens[0..<a] start early enough
        var restart = 0
        if a > 0 { a -= 1; restart = toks[a].start }

        // 2. Lex chunks from there until the old tokens can be reused.
        var fresh: [Tok] = []
        var freshComments: [Span] = []
        var freshTail: (kind: STHighlightKind, start: Int)? = nil
        var syncOld: Int? = nil          // index into the old tokens
        var syncPos = newLength          // position (new text) where reuse starts
        var chunkEnd = min(newLength, max(newEnd, restart) + 256)
        while true {
            let atEnd = chunkEnd >= newLength
            let src = SourceFile(name: "highlight", text: text.substring(with: NSRange(location: restart, length: chunkEnd - restart)))
            var u16 = [Int](repeating: restart, count: src.chars.count + 1)
            for (k, ch) in src.chars.enumerated() { u16[k + 1] = u16[k] + (ch.value > 0xFFFF ? 2 : 1) }
            let lex = TolerantLex.run(src)
            fresh.removeAll(keepingCapacity: true)
            syncOld = nil
            var complete = atEnd
            for t in lex.tokens {
                let s = u16[t.start], e = u16[t.end]
                // A token near the end of a chunk may continue (or lex differently) with more text.
                if !atEnd && e > chunkEnd - 3 { break }
                if s >= newEnd, s > restart {
                    let o = lowerBound(toks.count) { toks[$0].start < s - delta }
                    if o < toks.count, toks[o].start == s - delta, o >= a { syncOld = o; syncPos = s; complete = true; break }
                }
                fresh.append(Tok(start: s, end: e, kind: t.kind, word: STIncrementalHighlighter.word(t.text),
                                 isPseudo: t.kind == .identifier && STHighlighter.pseudo.contains(t.text)))
            }
            if complete {
                freshComments = lex.comments.compactMap { c in
                    let s = u16[c.start]
                    return s < syncPos ? Span(kind: .comment, start: s, end: u16[c.end]) : nil
                }
                if syncOld == nil { syncPos = newLength; freshTail = lex.tail.map { ($0.kind, u16[$0.start]) } }
                break
            }
            // No reuse nearby: usually a quote or bracket changed everything behind it, so grow fast.
            chunkEnd = min(newLength, restart + 8 * (chunkEnd - restart) + 256)
        }

        // 3. Splice tokens, comments and the tail; what lies behind moves with the text.
        let b = syncOld ?? toks.count
        let syncOldPos = syncOld.map { toks[$0].start } ?? Int.max
        let firstUnchanged = a + fresh.count
        toks.replaceSubrange(a..<b, with: fresh)
        steps.replaceSubrange(a..<b, with: repeatElement(-2, count: fresh.count))
        if delta != 0 {
            toks.withUnsafeMutableBufferPointer { p in
                var k = firstUnchanged
                while k < p.count { p[k].start += delta; p[k].end += delta; k += 1 }
            }
        }
        let c0 = lowerBound(comments.count) { comments[$0].start < restart }
        let c1 = lowerBound(comments.count) { comments[$0].start < syncOldPos }
        comments.replaceSubrange(c0..<c1, with: freshComments)
        STIncrementalHighlighter.shift(&comments, from: c0 + freshComments.count, by: delta)
        if syncOld != nil { if let t = tail { tail = (t.kind, t.start + delta) } } else { tail = freshTail }

        // 4. Class-syntax pass from a step safely before the first changed token.
        var r = max(0, min(a, toks.count) - maxLook)
        while r > 0 && steps[r] < 0 { r -= 1 }
        let state = r > 0 ? steps[r] : 0
        // toks[r] is an untouched token only if r < a; otherwise nothing before the lexing restart is kept.
        let structStart = r < a ? toks[r].start : restart
        let (spans, stop) = scan(from: r, depth: Int(state >> 1), inBody: state & 1 == 1, firstUnchanged: firstUnchanged)
        let structEnd = stop < toks.count ? toks[stop].start : newLength
        // Old spans between the restart and the stop are replaced; the ones behind move with the text.
        let oldStructEnd = stop < toks.count ? structEnd - delta : Int.max
        let s0 = lowerBound(structural.count) { structural[$0].start < structStart }
        let s1 = lowerBound(structural.count) { structural[$0].start < oldStructEnd }
        // Usually the pass finds what was there before (moved): then no colour changed because of it.
        var structuralChanged = spans.count != s1 - s0
        if !structuralChanged {
            for k in 0..<spans.count {
                let old = structural[s0 + k]
                let moved = old.start >= oldEnd ? delta : 0
                if old.end > editStart && old.start < oldEnd || old.kind != spans[k].kind || old.start + moved != spans[k].start || old.end + moved != spans[k].end {
                    structuralChanged = true
                    break
                }
            }
        }
        structural.replaceSubrange(s0..<s1, with: spans)
        STIncrementalHighlighter.shift(&structural, from: s0 + spans.count, by: delta)

        let from = structuralChanged ? min(restart, structStart) : restart
        let to = structuralChanged ? max(syncPos, structEnd) : syncPos
        return NSRange(location: from, length: max(0, min(to, newLength) - from))
    }

    private static func shift(_ spans: inout [Span], from: Int, by delta: Int) {
        guard delta != 0, from < spans.count else { return }
        spans.withUnsafeMutableBufferPointer { p in
            var k = from
            while k < p.count { p[k].start += delta; p[k].end += delta; k += 1 }
        }
    }

    /// First index in 0..<count for which `before` is false (`before` is true for a prefix).
    private func lowerBound(_ count: Int, _ before: (Int) -> Bool) -> Int {
        var lo = 0, hi = count
        while lo < hi {
            let mid = (lo + hi) / 2
            if before(mid) { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    // MARK: class syntax

    /// The class-syntax pass of `STHighlighter.classSyntaxSpans` from token `from` in the given state. Stops at the
    /// end, or at a step at or behind `firstUnchanged` whose recorded state is the same (answers that index).
    private func scan(from: Int, depth startDepth: Int, inBody startInBody: Bool, firstUnchanged: Int) -> ([Span], Int) {
        var out: [Span] = []
        let n = toks.count
        var reach = 0
        func kind(_ i: Int) -> TokenKind? { if i > reach { reach = i }; return i < n ? toks[i].kind : nil }
        func word(_ i: Int) -> UInt8 { if i > reach { reach = i }; return i < n ? toks[i].word : 0 }
        func isBin(_ i: Int, _ w: UInt8) -> Bool { kind(i) == .binary && word(i) == w }
        func pragma(_ i: Int) -> Int? {
            guard isBin(i, 4), kind(i + 1) == .keyword else { return nil }
            var j = i + 2
            while j < n && !isBin(j, 5) && kind(j) != .rbracket && j < i + 6 { j += 1 }
            guard isBin(j, 5) else { return nil }
            out.append(Span(kind: .pragma, start: toks[i].start, end: toks[j].end))
            return j + 1
        }
        var depth = startDepth
        var inBody = startInBody
        var i = from
        while i < n {
            let state = Int32(depth * 2 + (inBody ? 1 : 0))
            if i >= firstUnchanged && steps[i] == state { return (out, i) }
            let stepStart = i
            reach = i
            defer {
                steps[stepStart] = state
                var k = stepStart + 1
                while k < i && k < n { steps[k] = -1; k += 1 }
                if reach - stepStart > maxLook { maxLook = reach - stepStart }
            }
            let atBody = inBody && depth == 1
            if depth == 0 && kind(i) == .identifier {
                var nameIdx: Int? = nil, open: Int? = nil
                if kind(i + 1) == .keyword && word(i + 1) == 3 && kind(i + 2) == .identifier && kind(i + 3) == .lbracket { nameIdx = i + 2; open = i + 3 }
                else if kind(i + 1) == .identifier && word(i + 1) == 2 && kind(i + 2) == .lbracket { nameIdx = i; open = i + 2 }
                else if word(i + 1) == 1 && word(i + 2) == 2 && kind(i + 3) == .lbracket { nameIdx = i; open = i + 3 }
                if let ni = nameIdx, let o = open {
                    out.append(Span(kind: .classDefinition, start: toks[ni].start, end: toks[ni].end))
                    depth += 1; inBody = true; i = o + 1
                    continue
                }
            }
            if atBody {
                if let j = pragma(i) { i = j; continue }
                if kind(i) == .bar { i += 1; while kind(i) == .identifier { i += 1 }; if kind(i) == .bar { i += 1 }; continue }
                var j = i
                if kind(j) == .identifier && word(j + 1) == 1 && isBin(j + 2, 6) { j += 3 }
                var parts: [Int] = []
                if kind(j) == .identifier && kind(j + 1) == .lbracket { parts = [j]; j += 1 }
                else if kind(j) == .binary && kind(j + 1) == .identifier && kind(j + 2) == .lbracket { parts = [j]; j += 2 }
                else if kind(j) == .keyword {
                    var k = j
                    while kind(k) == .keyword && kind(k + 1) == .identifier { parts.append(k); k += 2 }
                    if kind(k) == .lbracket { j = k } else { parts = [] }
                }
                if !parts.isEmpty {
                    for p in parts { out.append(Span(kind: .methodSelector, start: toks[p].start, end: toks[p].end)) }
                    depth += 1
                    var k = j + 1
                    while true {
                        if let e = pragma(k) { k = e; continue }
                        if kind(k) == .bar { var b = k + 1; while kind(b) == .identifier { b += 1 }; if kind(b) == .bar { k = b + 1; continue } }
                        break
                    }
                    i = k
                    continue
                }
            }
            switch kind(i) {
            case .lbracket: depth += 1
            case .rbracket:
                if inBody && depth == 1 { inBody = false }
                depth = max(0, depth - 1)
            default: break
            }
            i += 1
        }
        return (out, n)
    }

    // MARK: reading

    /// The spans that touch a range, in the order to apply them (later ones override earlier ones).
    public func spans(in range: NSRange) -> [STHighlightSpan] {
        var out: [STHighlightSpan] = []
        let lo = range.location, hi = NSMaxRange(range)
        func add(_ k: STHighlightKind, _ s: Int, _ e: Int) {
            if e > s { out.append(STHighlightSpan(kind: k, location: s, length: e - s)) }
        }
        var i = lowerBound(toks.count) { toks[$0].end <= lo }
        while i < toks.count, toks[i].start < hi {
            let t = toks[i]
            switch t.kind {
            case .string: add(.string, t.start, t.end)
            case .symbol: add(.symbol, t.start, t.end)
            case .integer, .float: add(.number, t.start, t.end)
            case .character: add(.character, t.start, t.end)
            case .keyword: add(.keyword, t.start, t.end)
            case .identifier: if t.isPseudo { add(.pseudoVariable, t.start, t.end) }
            case .assign: add(.assignment, t.start, t.end)
            case .caret: add(.returnCaret, t.start, t.end)
            case .literalArrayStart, .dictStart, .byteArrayStart: add(.symbol, t.start, t.start + 1)
            default: break
            }
            i += 1
        }
        var c = lowerBound(comments.count) { comments[$0].end <= lo }
        while c < comments.count, comments[c].start < hi { add(.comment, comments[c].start, comments[c].end); c += 1 }
        if let t = tail, length > lo, t.start < hi { add(t.kind, t.start, length) }
        // Structural spans do not overlap each other and are sorted; a pragma can be long, so search by end.
        var s = lowerBound(structural.count) { structural[$0].end <= lo }
        while s < structural.count, structural[s].start < hi { add(structural[s].kind, structural[s].start, structural[s].end); s += 1 }
        return out
    }

    /// All spans (same colours as `STHighlighter.spans` of the text).
    public var allSpans: [STHighlightSpan] { spans(in: NSRange(location: 0, length: length)) }

    /// The bracket or quote that pairs with the one at `offset` (`( ) [ ] { }`, `#(` `#[` `#{`, string and
    /// comment quotes). Brackets inside strings and comments do not count. Nil if there is none or it does not match.
    public func pair(at offset: Int) -> (NSRange, NSRange)? {
        func one(_ p: Int) -> NSRange { NSRange(location: p, length: 1) }
        // Quotes of a comment or string.
        let ci = lowerBound(comments.count) { comments[$0].end <= offset }
        if ci < comments.count, comments[ci].start <= offset {
            let c = comments[ci]
            if offset == c.start || offset == c.end - 1 { return (one(c.start), one(c.end - 1)) }
            return nil
        }
        if let t = tail, offset >= t.start { return nil }
        let i = lowerBound(toks.count) { toks[$0].end <= offset }
        guard i < toks.count, toks[i].start <= offset else { return nil }
        let t = toks[i]
        func open(_ k: TokenKind) -> Int? {
            switch k {
            case .lparen, .literalArrayStart: return 0
            case .lbracket, .byteArrayStart: return 1
            case .lbrace, .dictStart: return 2
            default: return nil
            }
        }
        func close(_ k: TokenKind) -> Int? {
            switch k {
            case .rparen: return 0
            case .rbracket: return 1
            case .rbrace: return 2
            default: return nil
            }
        }
        if t.kind == .string {
            return offset == t.start || offset == t.end - 1 ? (one(t.start), one(t.end - 1)) : nil
        }
        if let ty = open(t.kind) {
            var depth = 0
            var k = i + 1
            while k < toks.count {
                if open(toks[k].kind) != nil { depth += 1 }
                else if let c = close(toks[k].kind) {
                    if depth == 0 { return c == ty ? (one(t.end - 1), one(toks[k].start)) : nil }
                    depth -= 1
                }
                k += 1
            }
            return nil
        }
        if let ty = close(t.kind) {
            var depth = 0
            var k = i - 1
            while k >= 0 {
                if close(toks[k].kind) != nil { depth += 1 }
                else if let o = open(toks[k].kind) {
                    if depth == 0 { return o == ty ? (one(toks[k].end - 1), one(t.start)) : nil }
                    depth -= 1
                }
                k -= 1
            }
        }
        return nil
    }
}
