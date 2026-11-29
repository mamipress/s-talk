import AppKit
import STalkCore

/// Editing aids of the code view: completion (Esc, ⌃Space), placeholders (Tab), quick help (⌃⌘?, ⌥-click),
/// auto-indent, and the hooks that keep colours and the bracket pair up to date.
extension CodeTextView {
    // MARK: completion

    /// Edit ▸ Complete and the standard `complete:` (Esc, F5): opens the completion list at the caret.
    public override func complete(_ sender: Any?) { completionController.show() }

    @objc public func completeCode(_ sender: Any?) { completionController.show() }

    public var isCompletionVisible: Bool { completionController.isVisible }
    /// Labels of the candidates in the open list.
    public var completionLabels: [String] { completionController.items.map { $0.label } }
    public var completionItems: [STCompletionItem] { completionController.items }
    public var completionSelectedLabel: String? {
        let i = completionController.selectedIndex
        return i >= 0 && i < completionController.items.count ? completionController.items[i].label : nil
    }
    /// The window of the completion list (for snapshots).
    public var completionWindow: NSWindow? { completionController.panel }
    public func dismissCompletion() { completionController.close() }

    /// Replaces the typed prefix by a completion (one undo step) and selects its first placeholder.
    func insertCompletion(_ text: String, replacing range: NSRange) {
        breakUndoCoalescing()      // the completion is its own undo step
        insertText(text, replacementRange: range)
        breakUndoCoalescing()
        undoManager?.setActionName("Complete")
        let ns = string as NSString
        let inserted = NSRange(location: range.location, length: (text as NSString).length)
        if let ph = STCompletionEngine.placeholder(in: ns, from: inserted.location), NSMaxRange(ph) <= NSMaxRange(inserted) {
            setSelectedRange(ph)
            scrollRangeToVisible(ph)
        }
    }

    /// Selects the next (previous) `‹placeholder›` near the caret. False if there is none.
    @discardableResult
    public func selectPlaceholder(forward: Bool = true) -> Bool {
        let sel = selectedRange()
        guard let ph = STCompletionEngine.placeholder(in: string as NSString, from: forward ? NSMaxRange(sel) : sel.location, forward: forward) else { return false }
        setSelectedRange(ph)
        scrollRangeToVisible(ph)
        return true
    }

    private var selectionIsPlaceholder: Bool {
        let sel = selectedRange()
        guard sel.length >= 2 else { return false }
        let t = (string as NSString).substring(with: sel)
        return t.hasPrefix("‹") && t.hasSuffix("›")
    }

    // MARK: keys and mouse

    public override func keyDown(with event: NSEvent) {
        if hasMarkedText() { super.keyDown(with: event); return }      // an input method is composing
        if completionController.handleKey(event) { return }
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        switch (event.keyCode, mods) {
        case (53, []):                       // Esc
            completionController.show()
        case (49, [.control]):               // ⌃Space
            completionController.show()
        case (48, []) where selectPlaceholder(forward: true): break          // Tab
        case (48, [.shift]) where selectPlaceholder(forward: false) || selectionIsPlaceholder: break   // ⇧Tab
        default:
            super.keyDown(with: event)
        }
    }

    /// ⌃⌘? also works in host apps whose menus do not have Quick Help.
    func handleEditingKeyEquivalent(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods == [.command, .control], let c = event.charactersIgnoringModifiers, c == "?" || c == "/" {
            showQuickHelp(nil)
            return true
        }
        return false
    }

    public override func mouseDown(with event: NSEvent) {
        completionController.close()
        // ⌥-click on a name or selector: quick help.
        if event.modifierFlags.intersection([.command, .control, .option, .shift]) == [.option], event.clickCount == 1 {
            let p = convert(event.locationInWindow, from: nil)
            if let i = characterIndex(at: p), showQuickHelp(at: i, exact: true) { return }
        }
        super.mouseDown(with: event)
    }

    /// The character under a point of the view, nil outside the text.
    func characterIndex(at point: NSPoint) -> Int? {
        guard let lm = layoutManager, let container = textContainer else { return nil }
        let origin = textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard glyph < lm.numberOfGlyphs, lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).contains(p) else { return nil }
        return lm.characterIndexForGlyph(at: glyph)
    }

    // MARK: quick help

    /// What s-talk knows about the selector, class or variable at an offset (default: the caret).
    public func quickHelp(at offset: Int? = nil) -> STQuickHelp? {
        STQuickHelpEngine.help(text: string, at: offset ?? selectedRange().location, selfObject: host?.evaluationReceiver)
    }

    /// Smalltalk ▸ Quick Help (⌃⌘?): shows a popover for the word at the caret.
    @objc public func showQuickHelp(_ sender: Any?) {
        if !showQuickHelp(at: selectedRange().location, exact: false) { NSSound.beep() }
    }

    /// `exact`: the offset must be inside a word (a click), not just behind it.
    @discardableResult
    func showQuickHelp(at offset: Int, exact: Bool) -> Bool {
        guard let help = quickHelp(at: offset), !exact || (help.range.location <= offset && offset < NSMaxRange(help.range)),
              let lm = layoutManager, let container = textContainer else { return false }
        quickHelpController?.close()
        let glyphs = lm.glyphRange(forCharacterRange: help.range, actualCharacterRange: nil)
        var rect = lm.boundingRect(forGlyphRange: glyphs, in: container)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        let c = QuickHelpController(help)
        quickHelpController = c
        c.show(relativeTo: rect, of: self)
        return true
    }

    /// The open quick help, if any (tests and snapshots).
    public var quickHelpShown: STQuickHelp? { quickHelpController?.popover.isShown == true ? quickHelpController?.help : nil }
    public var quickHelpWindow: NSWindow? { quickHelpController?.popover.isShown == true ? quickHelpController?.view.window : nil }
    public var quickHelpButtonTitles: [String] { quickHelpController?.buttons.map { $0.title } ?? [] }
    /// Presses a button of the open quick help by title. `openURL` receives the URL of the documentation search
    /// instead of the browser when given.
    @discardableResult
    public func pressQuickHelpButton(_ title: String, openURL: ((URL) -> Void)? = nil) -> Bool {
        guard let c = quickHelpController, let b = c.buttons.first(where: { $0.title == title }) else { return false }
        if let o = openURL { c.openURL = o }
        b.performClick(nil)
        return true
    }
    public func dismissQuickHelp() { quickHelpController?.close(); quickHelpController = nil }

    // MARK: auto-indent

    /// Return keeps the indentation of the current line.
    public override func insertNewline(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let line = ns.lineRange(for: NSRange(location: sel.location, length: 0))
        var end = line.location
        while end < sel.location, end < ns.length, ns.character(at: end) == 32 || ns.character(at: end) == 9 { end += 1 }
        let indent = ns.substring(with: NSRange(location: line.location, length: end - line.location))
        if indent.isEmpty { super.insertNewline(sender); return }
        insertText("\n" + indent, replacementRange: sel)
    }

    // MARK: colours and bracket pair

    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard !stillSelecting, let h = highlighter else { return }
        // During an edit the pair is updated when the edit is flushed.
        if !h.hasPendingEdits { h.updatePair() }
        completionController.selectionDidChange()
    }

    public override func viewWillDraw() {
        highlighter?.paintUnpainted()
        super.viewWillDraw()
    }

    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let o = scrollObserver { NotificationCenter.default.removeObserver(o); scrollObserver = nil }
        guard let clip = superview as? NSClipView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.highlighter?.paintUnpainted() }
        }
    }

    /// The first time a code view gets the focus, the runtime index for completion starts loading in the background.
    public override func becomeFirstResponder() -> Bool {
        STCompletionEngine.warmUp()
        return super.becomeFirstResponder()
    }

    public override func resignFirstResponder() -> Bool {
        completionController.close()
        return super.resignFirstResponder()
    }

    // MARK: highlighting checks (tests and measurements)

    /// Compares the colours shown with a full pass over the text; nil if they are identical.
    /// `paintAll` false: only what has been painted (the visible part) is compared.
    public func highlightMismatch(paintAll: Bool = true) -> String? { highlighter.mismatch(paintAll: paintAll) }
    /// The full pass used before highlighting became incremental (reference for measurements).
    public func highlightFullPass() { highlighter.applyFull() }
    /// Characters repainted so far, and the range the last edit invalidated.
    public var highlightPaintedCharacters: Int { highlighter.paintedCharacters }
    public var highlightLastDamage: NSRange { highlighter.lastDamage }
    /// Seconds spent in incremental highlighting so far.
    public var highlightUpdateSeconds: Double { highlighter.updateSeconds }
    /// The bracket / quote pair highlighted at the caret (empty if none).
    public var highlightedPair: [NSRange] { highlighter.highlightedPair }
}
