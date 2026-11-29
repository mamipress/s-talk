import AppKit
import STalkCore

/// What a code view evaluates against and where it reports.
@MainActor
public protocol CodeEvaluationHost: AnyObject {
    /// `self` during evaluation (nil in workspaces, the inspected object in inspectors).
    var evaluationReceiver: AnyObject? { get }
    func codeView(_ view: CodeTextView, didFail error: STError)
    func codeView(_ view: CodeTextView, inspect value: AnyObject?)
}

/// Result of one Do it / Print it / Inspect it.
public struct CodeEvaluation {
    public let range: NSRange
    public let value: AnyObject?
    public let error: STError?
    /// Range of the offending source in the text view, when known.
    public let errorRange: NSRange?
    /// True when the evaluation was terminated in the debugger (nothing is shown).
    public internal(set) var terminated = false
    /// True when the text changed (or the view left its window) while the evaluation ran — it can pause in the
    /// debugger for any time. `range` and `errorRange` then refer to the old text and are not applied.
    public internal(set) var textChanged = false
}

/// Plain-text Smalltalk editor with Do it (⌘D), Print it (⌘P) and Inspect it (⌘I).
/// Completion, quick help, auto-indent and bracket matching are in CodeTextView+Editing.swift.
@MainActor
public final class CodeTextView: NSTextView {
    public weak var host: CodeEvaluationHost?
    /// Name used for backtraces (e.g. "Workspace").
    public var codeName = "Workspace"
    var highlighter: SyntaxHighlighter!
    lazy var completionController = CompletionController(self)
    var quickHelpController: QuickHelpController?
    var scrollObserver: NSObjectProtocol?
    /// Counts text changes (ranges computed before an evaluation are checked against it afterwards).
    private(set) var textEditCount = 0
    /// Evaluates instead of compiling and running at the top level (the debugger's frame pane). It reports the
    /// source it compiled (for error positions) through the callback.
    public var customEvaluator: ((String, (SourceFile) -> Void) throws -> AnyObject?)?

    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    /// A TextKit 1 code view inside a scroll view.
    public static func make(text: String = "") -> (NSScrollView, CodeTextView) {
        let storage = NSTextStorage()
        let lm = NSLayoutManager()
        storage.addLayoutManager(lm)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        lm.addTextContainer(container)
        let tv = CodeTextView(frame: NSRect(x: 0, y: 0, width: 500, height: 300), textContainer: container)
        tv.configure()
        tv.string = text
        return (embedInScrollView(tv), tv)
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = true
        isEditable = true
        isSelectable = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        font = CodeTextView.font
        typingAttributes = CodeTextView.codeAttributes
        textColor = .textColor
        backgroundColor = .textBackgroundColor
        insertionPointColor = .textColor
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        smartInsertDeleteEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        textContainerInset = NSSize(width: 6, height: 6)
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        highlighter = SyntaxHighlighter(self)
    }

    /// Setting the text programmatically colours it at once (there is no `didChangeText` for it).
    public override var string: String {
        get { super.string }
        set {
            super.string = newValue
            textEditCount &+= 1
            // Text typed after an emoji, or set after everything was deleted, would keep a fallback font.
            if let ts = textStorage, ts.length > 0 { ts.addAttribute(.font, value: CodeTextView.font, range: NSRange(location: 0, length: ts.length)) }
            typingAttributes = CodeTextView.codeAttributes
            highlighter?.flush()
        }
    }

    static var codeAttributes: [NSAttributedString.Key: Any] { [.font: CodeTextView.font, .foregroundColor: NSColor.textColor] }

    /// Typed text always gets the code font (behind an emoji the typing attributes would carry its font).
    public override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        if typingAttributes[.font] as? NSFont != CodeTextView.font { typingAttributes = CodeTextView.codeAttributes }
        return super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
    }

    public override func didChangeText() {
        textEditCount &+= 1
        super.didChangeText()
        highlighter.flush()
        completionController.textDidChange()
    }

    /// Applies syntax colouring to the whole text now (normally only edited and visible text is coloured,
    /// right after each edit).
    public func highlightNow() { highlighter.flush(all: true) }

    // MARK: actions

    @objc public func doIt(_ sender: Any?) { _ = performDoIt() }
    @objc public func printIt(_ sender: Any?) { _ = performPrintIt() }
    @objc public func inspectIt(_ sender: Any?) { _ = performInspectIt() }

    @discardableResult public func performDoIt() -> CodeEvaluation? {
        guard let ev = evaluateSelectionOrLine() else { return nil }
        if ev.error != nil { report(ev) }
        return ev
    }

    @discardableResult public func performPrintIt() -> CodeEvaluation? {
        guard let ev = evaluateSelectionOrLine() else { return nil }
        if ev.terminated { return ev }
        if ev.error != nil { report(ev); return ev }
        let printed = STalk.shared.interpreter.printString(ev.value)
        let insertAt = NSMaxRange(ev.range)
        guard !ev.textChanged, insertAt <= (string as NSString).length else {
            // The text was edited while the evaluation was paused: do not insert at a stale position.
            STalk.shared.transcript.post("Print it: \(printed)  (not inserted: the text changed during the evaluation)\n", style: .info)
            return ev
        }
        let text = " " + printed
        let r = NSRange(location: insertAt, length: 0)
        if shouldChangeText(in: r, replacementString: text) {
            textStorage?.replaceCharacters(in: r, with: NSAttributedString(string: text, attributes: typingAttributes))
            didChangeText()
            undoManager?.setActionName("Print It")
        }
        let sel = NSRange(location: insertAt + 1, length: (printed as NSString).length)
        setSelectedRange(sel)
        scrollRangeToVisible(sel)
        return ev
    }

    @discardableResult public func performInspectIt() -> CodeEvaluation? {
        guard let ev = evaluateSelectionOrLine() else { return nil }
        if ev.terminated { return ev }
        if ev.error != nil { report(ev); return ev }
        if let h = host { h.codeView(self, inspect: ev.value) } else { STalk.shared.inspect(ev.value) }
        return ev
    }

    private func report(_ ev: CodeEvaluation) {
        if !ev.textChanged, let r = ev.errorRange, NSMaxRange(r) <= (string as NSString).length {
            setSelectedRange(r)
            scrollRangeToVisible(r)
        }
        if let e = ev.error { host?.codeView(self, didFail: e) }
    }

    /// The selection, or the current line (without its newline) when nothing is selected.
    public func evaluationRange() -> NSRange {
        let ns = string as NSString
        let sel = selectedRange()
        if sel.length > 0 { return sel }
        var line = ns.lineRange(for: NSRange(location: min(sel.location, ns.length), length: 0))
        while line.length > 0, let last = ns.substring(with: NSRange(location: NSMaxRange(line) - 1, length: 1)).unicodeScalars.first,
              CharacterSet.newlines.contains(last) {
            line.length -= 1
        }
        return line
    }

    /// Evaluates the selection or current line. Nil if there is nothing to evaluate.
    public func evaluateSelectionOrLine() -> CodeEvaluation? {
        let range = evaluationRange()
        let ns = string as NSString
        let text = ns.substring(with: range)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { NSSound.beep(); return nil }
        let edits = textEditCount, hadWindow = window != nil
        // Closing a window does not detach its views: watch for the close while the evaluation may be paused.
        var closed = false
        let token = window.map { w in
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: nil) { _ in closed = true }
        }
        var ev = evaluate(text, at: range)
        if let t = token { NotificationCenter.default.removeObserver(t) }
        ev.textChanged = textEditCount != edits || closed || (hadWindow && window == nil)
        return ev
    }

    func evaluate(_ text: String, at range: NSRange) -> CodeEvaluation {
        let I = STalk.shared.interpreter
        var source: SourceFile? = nil
        do {
            var last: AnyObject? = nil
            if let custom = customEvaluator {
                last = try custom(text) { source = $0 }
            } else {
                let u = try I.compile(text, name: codeName)
                source = u.source
                for s in u.statements { last = try I.run(s, receiver: host?.evaluationReceiver) }
            }
            return CodeEvaluation(range: range, value: last, error: nil, errorRange: nil)
        } catch is STTerminated {
            var ev = CodeEvaluation(range: range, value: nil, error: nil, errorRange: nil)
            ev.terminated = true
            return ev
        } catch let e as STError {
            return CodeEvaluation(range: range, value: nil, error: e, errorRange: errorRange(e, source: source, text: text, base: range.location))
        } catch {
            let e = STRuntimeError()
            e.messageText = "\(error)"
            return CodeEvaluation(range: range, value: nil, error: e, errorRange: nil)
        }
    }

    /// Maps an error position (syntax error line/column or the innermost frame in this text) to a text range.
    private func errorRange(_ e: STError, source: SourceFile?, text: String, base: Int) -> NSRange? {
        let u16: Int
        if let se = e as? STSyntaxError {
            let src = SourceFile(name: "", text: text)
            u16 = src.utf16Offset(src.offset(line: se.line, column: se.column))
        } else if let src = source, let f = e.frames.first(where: { $0.source === src }) {
            u16 = src.utf16Offset(f.offset)
        } else {
            return nil
        }
        let ns = text as NSString
        guard u16 <= ns.length else { return nil }
        var end = u16
        func ch(_ i: Int) -> Unicode.Scalar? { i < ns.length ? UnicodeScalar(ns.character(at: i)) : nil }
        if let c = ch(end), CharacterSet.letters.contains(c) || c == "_" {
            while let c = ch(end), CharacterSet.alphanumerics.contains(c) || c == "_" { end += 1 }
            if ch(end) == ":" { end += 1 }
        } else if let c = ch(end), "+-*/\\<>=~@%&?,!|".unicodeScalars.contains(c) {
            while let c = ch(end), "+-*/\\<>=~@%&?,!|".unicodeScalars.contains(c) { end += 1 }
        } else if end < ns.length {
            end += 1
        }
        return NSRange(location: base + u16, length: max(0, end - u16))
    }

    // ⌘D / ⌘P / ⌘I also work in host apps whose menus do not have these items.
    public override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, handleEditingKeyEquivalent(event) { return true }
        guard window?.firstResponder === self,
              event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              let c = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        switch c {
        case "d": doIt(nil); return true
        case "p": printIt(nil); return true
        case "i": inspectIt(nil); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }
}
