import AppKit
import STalkCore

/// Colours code with the STalkCore lexer using layout-manager temporary attributes:
/// they do not touch the text storage, so undo and typing are unaffected.
///
/// Incremental: every character edit of the text storage (typing, undo, `string = ...`) is recorded and handed to
/// `STIncrementalHighlighter`, which answers the range whose colours may have changed. Only that range is
/// repainted, and of a large range only the visible part (the rest is painted when it scrolls into view).
@MainActor
final class SyntaxHighlighter {
    static func color(_ k: STHighlightKind) -> NSColor {
        switch k {
        case .comment: return .secondaryLabelColor
        case .string, .character: return .systemRed
        case .symbol: return .systemPurple
        case .number: return .systemBlue
        case .keyword: return .systemTeal
        case .pseudoVariable: return .systemIndigo
        case .assignment, .returnCaret: return .systemOrange
        case .classDefinition: return .systemBrown
        case .methodSelector: return .systemGreen
        case .pragma: return .systemGray
        }
    }

    /// Background of the bracket / quote pair at the caret.
    static let pairColor = NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return NSColor.systemYellow.withAlphaComponent(dark ? 0.45 : 0.55)
    }

    private weak var textView: NSTextView?
    let model = STIncrementalHighlighter()
    private var loaded = false
    /// Edits since the last update of the model, merged: old `start..<oldEnd` became `start..<newEnd`.
    private var pending: (start: Int, oldEnd: Int, newEnd: Int)?
    /// Characters whose colours in the model have not been applied yet (they were not visible).
    private var unpainted = IndexSet()
    private var scheduled = false
    private var observer: NSObjectProtocol?
    private var pairRanges: [NSRange] = []
    /// Ranges larger than this are painted only where visible.
    static let eagerLimit = 6000
    /// Counters for tests and measurements.
    private(set) var paintedCharacters = 0
    private(set) var lastDamage = NSRange(location: 0, length: 0)
    /// Time spent updating the model and painting, in seconds (cumulative).
    private(set) var updateSeconds = 0.0

    init(_ tv: NSTextView) {
        textView = tv
        guard let ts = tv.textStorage else { return }
        observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: ts, queue: nil) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self = self, let ts = note.object as? NSTextStorage, ts.editedMask.contains(.editedCharacters) else { return }
                self.noteEdit(ts.editedRange, delta: ts.changeInLength)
            }
        }
    }

    deinit { if let o = observer { NotificationCenter.default.removeObserver(o) } }

    var hasPendingEdits: Bool { pending != nil || !loaded }

    /// Records an edit (range in the text after the edit). The layout manager has not processed it yet,
    /// so colours are applied later: by `flush()` from `didChangeText`, or on the next run-loop turn.
    private func noteEdit(_ range: NSRange, delta: Int) {
        let eStart = range.location, eNew = NSMaxRange(range), eOld = eNew - delta
        if let p = pending {
            // Both in the coordinates before this edit: the earlier region is p.start..<p.newEnd.
            let grow = max(0, eOld - p.newEnd)
            pending = (min(p.start, eStart), p.oldEnd + grow, max(p.newEnd, eOld) + delta)
        } else {
            pending = (eStart, eOld, eNew)
        }
        if !unpainted.isEmpty { unpainted.shift(startingAt: eOld, by: delta) }
        for i in pairRanges.indices where pairRanges[i].location >= eOld { pairRanges[i].location += delta }
        schedule()
    }

    /// Applies pending edits on the next run-loop turn (edits not followed by `didChangeText`).
    func schedule() {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduled = false
                self?.flush()
            }
        }
    }

    /// Brings the model up to date and paints what changed. `all`: also what is not visible.
    func flush(all: Bool = false) {
        guard let tv = textView, let ts = tv.textStorage else { return }
        let t0 = DispatchTime.now().uptimeNanoseconds
        defer { updateSeconds += Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 }
        let text = ts.mutableString
        var damage: NSRange? = nil
        if !loaded {
            model.reset(text)
            loaded = true
            pending = nil
            unpainted = IndexSet()
            damage = NSRange(location: 0, length: text.length)
        } else if let p = pending {
            pending = nil
            damage = model.edited(text, start: p.start, oldEnd: p.oldEnd, newEnd: p.newEnd)
        }
        if let d = damage {
            lastDamage = d
            if d.length > 0 { unpainted.insert(integersIn: d.location..<NSMaxRange(d)) }
        }
        paintUnpainted(all: all || (damage?.length ?? 0) <= SyntaxHighlighter.eagerLimit && unpainted.count <= SyntaxHighlighter.eagerLimit)
        if damage != nil { updatePair() }
    }

    /// Paints the part of the unpainted characters that is visible (or all of them).
    func paintUnpainted(all: Bool = false) {
        guard !unpainted.isEmpty, pending == nil, loaded, let tv = textView, let ts = tv.textStorage else { return }
        let length = ts.length
        var todo = unpainted
        if !all {
            guard let vis = visibleCharacterRange(tv), vis.length > 0 else { return }
            todo = unpainted.intersection(IndexSet(integersIn: vis.location..<NSMaxRange(vis)))
        }
        for r in todo.rangeView {
            let range = NSRange(location: r.lowerBound, length: min(r.upperBound, length) - r.lowerBound)
            if range.length > 0 { paint(range) }
        }
        unpainted.subtract(todo)
    }

    /// The characters in the visible rectangle, with a margin.
    private func visibleCharacterRange(_ tv: NSTextView) -> NSRange? {
        guard let lm = tv.layoutManager, let container = tv.textContainer else { return nil }
        let rect = tv.visibleRect
        guard !rect.isEmpty else { return nil }
        let origin = tv.textContainerOrigin
        let glyphs = lm.glyphRange(forBoundingRect: rect.offsetBy(dx: -origin.x, dy: -origin.y), in: container)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let length = tv.textStorage?.length ?? 0
        let lo = max(0, chars.location - 2000), hi = min(length, NSMaxRange(chars) + 2000)
        return NSRange(location: lo, length: hi - lo)
    }

    private func paint(_ range: NSRange) {
        guard let lm = textView?.layoutManager else { return }
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
        for s in model.spans(in: range) {
            let r = NSIntersectionRange(range, NSRange(location: s.location, length: s.length))
            if r.length > 0 { lm.addTemporaryAttribute(.foregroundColor, value: SyntaxHighlighter.color(s.kind), forCharacterRange: r) }
        }
        paintedCharacters += range.length
    }

    /// The pass used before highlighting became incremental: clears and colours the whole text.
    /// Kept as the reference for tests and measurements.
    func applyFull() {
        flush()
        guard let tv = textView, let lm = tv.layoutManager, let ts = tv.textStorage else { return }
        let full = NSRange(location: 0, length: ts.length)
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
        for s in STHighlighter.spans(ts.string) {
            let r = NSRange(location: s.location, length: s.length)
            guard NSMaxRange(r) <= ts.length else { continue }
            lm.addTemporaryAttribute(.foregroundColor, value: SyntaxHighlighter.color(s.kind), forCharacterRange: r)
        }
        unpainted = IndexSet()      // everything is painted now
    }

    /// Compares the colours on screen with a full pass over the text. Nil if they are the same
    /// (unpainted, not visible characters are skipped unless `paintAll`).
    func mismatch(paintAll: Bool) -> String? {
        guard let tv = textView, let lm = tv.layoutManager, let ts = tv.textStorage else { return "no text view" }
        flush(all: paintAll)
        var want = [NSColor?](repeating: nil, count: ts.length)
        for s in STHighlighter.spans(ts.string) {
            for i in s.location..<min(ts.length, s.location + s.length) { want[i] = SyntaxHighlighter.color(s.kind) }
        }
        var modelWant = [NSColor?](repeating: nil, count: ts.length)
        for s in model.allSpans {
            for i in min(ts.length, s.location)..<min(ts.length, s.location + s.length) { modelWant[i] = SyntaxHighlighter.color(s.kind) }
        }
        if let k = (0..<ts.length).first(where: { modelWant[$0] != want[$0] }) { return "the incremental model differs from a full pass at character \(k) of \(ts.length)" }
        var i = 0
        while i < ts.length {
            var eff = NSRange(location: 0, length: 0)
            let have = lm.temporaryAttribute(.foregroundColor, atCharacterIndex: i, effectiveRange: &eff) as? NSColor
            let end = min(ts.length, max(i + 1, NSMaxRange(eff)))
            for k in i..<end where !unpainted.contains(k) && have != want[k] {
                let ns = ts.string as NSString
                let line = ns.substring(with: ns.lineRange(for: NSRange(location: k, length: 0))).trimmingCharacters(in: .newlines)
                return "character \(k) of \(ts.length) is \(have.map { "\($0)" } ?? "uncoloured"), expected \(want[k].map { "\($0)" } ?? "uncoloured"); line: \(line)"
            }
            i = end
        }
        return nil
    }

    // MARK: bracket / quote pair at the caret

    /// Highlights the bracket or quote next to the caret and its partner.
    func updatePair() {
        guard let tv = textView, let lm = tv.layoutManager, let ts = tv.textStorage, pending == nil, loaded else { return }
        for r in pairRanges where NSMaxRange(r) <= ts.length { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r) }
        pairRanges = []
        let sel = tv.selectedRange()
        guard sel.length == 0, tv.window?.firstResponder === tv || tv.window == nil else { return }
        var found: (NSRange, NSRange)? = nil
        if sel.location > 0 { found = model.pair(at: sel.location - 1) }
        if found == nil, sel.location < ts.length { found = model.pair(at: sel.location) }
        guard let (a, b) = found, NSMaxRange(a) <= ts.length, NSMaxRange(b) <= ts.length else { return }
        for r in [a, b] { lm.addTemporaryAttribute(.backgroundColor, value: SyntaxHighlighter.pairColor, forCharacterRange: r) }
        pairRanges = [a, b]
    }

    var highlightedPair: [NSRange] { pairRanges }
}
