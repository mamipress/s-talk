import AppKit
import STalkCore
import STalkKit

/// Editor selftests: completion (engine and list), quick help, incremental highlighting, auto-indent,
/// bracket pairs and the unsaved-changes confirmation.
@MainActor
extension SelfTests {
    static var editor: [STSelfTest.Scenario] {
        [
            .init("editor-completion-engine", editorCompletionEngine),
            .init("editor-completion-scope", editorCompletionScope),
            .init("editor-completion-ui", editorCompletionUI),
            .init("editor-quick-help", editorQuickHelp),
            .init("editor-quick-help-ui", editorQuickHelpUI),
            .init("editor-highlight-incremental", editorHighlightIncremental),
            .init("editor-highlight-large", editorHighlightLarge),
            .init("editor-indent-pairs", editorIndentPairs),
            .init("editor-close-confirm", editorCloseConfirm),
            .init("editor-context-menu", editorContextMenu),
        ]
    }

    // MARK: helpers

    /// Sends a synthesized key-down to a window (it goes to the first responder's keyDown:).
    static func key(_ w: NSWindow?, _ code: UInt16, _ chars: String, mods: NSEvent.ModifierFlags = []) {
        guard let w = w, let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                                  windowNumber: w.windowNumber, context: nil, characters: chars, charactersIgnoringModifiers: chars,
                                                  isARepeat: false, keyCode: code) else { return }
        w.sendEvent(e)
    }
    /// Snapshot of a window including its frame view (a popover draws its bubble there), light and dark.
    static func snapshotWithFrame(_ t: STSelfTest, _ window: NSWindow?, _ name: String) {
        guard let w = window, let view = w.contentView?.superview ?? w.contentView else { t.fail("snapshot \(name): no window"); return }
        let original = w.appearance
        for (suffix, appearance) in [("", NSAppearance(named: .aqua)), ("-dark", NSAppearance(named: .darkAqua))] {
            w.appearance = appearance
            view.needsDisplay = true
            w.displayIfNeeded()
            t.pump(0.05)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { t.fail("snapshot \(name): no bitmap"); continue }
            view.cacheDisplay(in: view.bounds, to: rep)
            let url = t.shotsDirectory.appendingPathComponent(name + suffix + ".png")
            if let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil {
                t.log("  shot \(url.path) (\(Int(view.bounds.width))x\(Int(view.bounds.height)))")
            } else { t.fail("snapshot \(name): could not write \(url.path)") }
        }
        w.appearance = original
    }

    static let escKey: UInt16 = 53, returnKey: UInt16 = 36, tabKey: UInt16 = 48, downKey: UInt16 = 125, upKey: UInt16 = 126, spaceKey: UInt16 = 49

    /// Completions for a text with the caret at the end (or at the `|` marker).
    static func complete(_ text: String, selfObject: AnyObject? = nil) -> (request: STCompletionRequest?, items: [STCompletionItem]) {
        var t = text
        var caret = (text as NSString).length
        let bar = (text as NSString).range(of: "‸")
        if bar.location != NSNotFound { t = (text as NSString).replacingCharacters(in: bar, with: ""); caret = bar.location }
        return STCompletionEngine.completions(text: t, caret: caret, selfObject: selfObject)
    }

    static func labels(_ text: String, selfObject: AnyObject? = nil) -> [String] { complete(text, selfObject: selfObject).items.map { $0.label } }

    static func waitForIndex(_ t: STSelfTest) -> Bool {
        STCompletionEngine.warmUp()
        let t0 = Date()
        let ok = t.wait(60) { STCompletionEngine.isIndexLoaded }
        t.check(ok, String(format: "the runtime index (class names, selectors) loads in the background (%.1f s)", Date().timeIntervalSince(t0)))
        return ok
    }

    static let counterSource = """
    NSObject subclass: EdCounter [
        | count step |
        Shared := nil.
        init [ super init. count := 0. step := 1. ^ self ]
        increment [ "Adds the step to the count." count := count + step. ^ count ]
        add: amount times: n [ | total | total := amount * n. count := count + total. ^ count ]
        EdCounter class >> startingAt: n [ | c | c := self new. c add: n times: 1. ^ c ]
    ]

    """

    // MARK: completion engine

    static func editorCompletionEngine(_ t: STSelfTest) {
        guard waitForIndex(t) else { return }
        ev(t, "edArr := NSMutableArray new. edDict := NSMutableDictionary new. edName := 'abc'. edClass := NSString.")
        // Class names and globals at the start of an expression.
        let classes = labels("x := NSMutableStr")
        t.check(classes.first == "NSMutableString", "class names: 'NSMutableStr' offers NSMutableString first", "\(classes.prefix(5))")
        let tr = labels("Tr")
        t.check(tr.first == "Transcript", "globals: 'Tr' offers Transcript first", "\(tr.prefix(6))")
        let low = labels("x := tr")
        t.check(low.first == "true" && low.contains("Transcript"), "exact-case matches come first: 'tr' offers true, then Transcript", "\(low.prefix(4))")
        let vars = complete("edA")
        t.check(vars.items.first?.label == "edArr" && vars.items.first?.detail.contains("workspace variable") == true, "workspace variables with the class of their value",
                "\(vars.items.prefix(3).map { $0.label + " / " + $0.detail })")
        let sysNames = labels("s")
        t.check(sysNames.contains("sys") && sysNames.contains("self") && sysNames.contains("super"), "sys and pseudo-variables", "\(sysNames.prefix(8))")

        // Selectors for a class name: class methods and class primitives, not instance methods.
        let cls = complete("NSString stringW")
        t.check(cls.request?.receiver.summary == "NSString class" && cls.items.contains { $0.label == "stringWithFormat:" } && cls.items.contains { $0.label == "stringWithString:" },
                "class name receiver: class methods of NSString", "\(cls.items.prefix(6).map { $0.label })")
        t.check(!labels("NSString len").contains("length") && labels("NSString ne").contains("new"), "class side only (no 'length', but inherited 'new')")
        // A workspace variable holding a live object: its class's methods and the primitives of its kind.
        let arr = complete("edArr add")
        t.check(arr.request?.receiver.isKnown == true && arr.items.contains { $0.label == "addObject:" && $0.detail.contains("Array") }
                && arr.items.contains { $0.label == "add:" && $0.detail == "s-talk primitive" },
                "live workspace variable: ObjC methods and s-talk primitives", "\(arr.request?.receiver.summary ?? "?"): \(arr.items.prefix(6).map { $0.label + " / " + $0.detail })")
        let all = labels("edArr ")
        t.check(all.contains("do:") && all.contains("collect:") && all.contains("at:") && all.contains("count") && all.contains("objectAtIndex:") && !all.contains("stringWithFormat:"),
                "empty prefix after a known receiver lists all its messages (\(all.count))")
        t.check(labels("edClass stringW").contains("stringWithFormat:"), "a variable holding a class completes class methods")
        // Literals.
        t.check(labels("'abc' si").contains("size") && labels("'abc' substr").contains("substringFromIndex:"), "string literal: primitives and NSString methods")
        t.check(labels("#(1 2 3) col").contains("collect:") && labels("{1. 2} inj").contains("inject:into:"), "array literals")
        t.check(labels("[:x | x] val").contains("value:") && labels("3 timesR").contains("timesRepeat:") && labels("#{#a -> 1} keysA").contains("keysAndValuesDo:"),
                "block, number and dictionary literals")
        let bool = complete("true ifT")
        t.check(bool.items.first { $0.label == "ifTrue:ifFalse:" }?.insertion == "ifTrue: ‹block› ifFalse: ‹block›", "keyword selectors insert every part with placeholders",
                "\(bool.items.map { $0.label + " => " + $0.insertion })")
        // `Class new` / `Class alloc init`.
        t.check(labels("NSMutableDictionary new setO").contains("setObject:forKey:") && labels("NSMutableArray new col").contains("collect:") && labels("v := NSView alloc init setFr").contains("setFrame:"), "'Class new' and 'Class alloc init' are instances of the class")
        // sys and Transcript.
        t.check(labels("sys bro").contains("browse:") && labels("Transcript sho").contains("showCr:"), "sys and Transcript primitives")
        // Unknown receiver: selectors by prefix from the global set.
        let unk = complete("someUnknownThing setObject")
        let so = unk.items.first { $0.label == "setObject:forKey:" }
        t.check(unk.request?.receiver.isKnown == false && so?.insertion == "setObject: ‹object› forKey: ‹key›",
                "unknown receiver: selectors of public framework classes by prefix", "\(unk.items.prefix(5).map { $0.label + " / " + $0.detail })")
        t.check(labels("someUnknownThing ").contains("do:") && !labels("someUnknownThing ").contains("setObject:forKey:"),
                "unknown receiver without a prefix: only s-talk primitives and Smalltalk methods")
        t.check(STCompletionEngine.insertion(for: "setFrame:display:", types: "v@:{CGRect={CGPoint=dd}{CGSize=dd}}B") == "setFrame: ‹rect› display: ‹flag›",
                "placeholders use the ObjC argument types where they say more", STCompletionEngine.insertion(for: "setFrame:display:", types: "v@:{CGRect={CGPoint=dd}{CGSize=dd}}B"))
        // Symbols complete selectors without placeholders.
        t.check(complete("x perform: #objectAtI").items.first?.insertion == "objectAtIndex:", "inside a symbol literal: bare selectors")
        // No completion in comments and strings; nothing is evaluated.
        t.check(complete("\"a comment edA").request == nil && complete("'a string edA").request == nil && complete("x := 'done' \"c\" edA").request != nil,
                "no completion inside comments and strings")
        ev(t, "edCalls := 0. edProbe := [edCalls := edCalls + 1. NSMutableArray new].")
        _ = labels("edProbe value add"); _ = labels("(edProbe value) "); _ = labels("edProbe ")
        t.check((ev(t, "edCalls") as? NSNumber)?.intValue == 0, "completion never evaluates the code it completes")
        // A cascade and a keyword argument.
        t.check(labels("edArr add: 1; addO").contains("addObject:"), "after ';' selectors are offered (receiver not worked out)")
        t.check(labels("edArr addObject: edN").first == "edName", "a keyword argument is an expression")

        // Extension point (names that are not in the SDK metadata, so only this provider can offer them).
        let provider = STCompletionEngine.addProvider { r in
            guard r.position == .expression else { return [] }
            return ["STProbeConstantAlpha", "STProbeConstantBeta"].filter { STCompletionEngine.matches($0, prefix: r.prefix) }
                .map { STCompletionItem(label: $0, detail: "constant", kind: .other) }
        }
        let ext = complete("mask := STProbeC")
        t.check(ext.items.contains { $0.label == "STProbeConstantAlpha" && $0.detail == "constant" }, "a registered provider adds candidates", "\(ext.items.map { $0.label })")
        STCompletionEngine.removeProvider(provider)
        t.check(!labels("mask := STProbeC").contains("STProbeConstantAlpha"), "and can be removed")
        // The built-in provider for SDK constants (STSDKCompletions).
        let sdk = complete("mask := NSWindowStyleM")
        t.check(sdk.items.contains { $0.label == "NSWindowStyleMaskTitled" && $0.detail == "= 1" }, "SDK enum cases are offered with their values", "\(sdk.items.map { $0.label + " " + $0.detail })")
    }

    static func editorCompletionScope(_ t: STSelfTest) {
        guard waitForIndex(t) else { return }
        // Not filed in: everything comes from the text.
        let body = counterSource.replacingOccurrences(of: "EdCounter", with: "EdDraft")
        func inMethod(_ code: String) -> String { body.replacingOccurrences(of: "total := amount * n.", with: "total := amount * n. " + code + "‸") }
        let am = complete(inMethod("x := am"))
        t.check(am.items.first?.label == "amount" && am.items.first?.detail == "argument", "method arguments", "\(am.items.prefix(3).map { $0.label + " / " + $0.detail })")
        let tot = complete(inMethod("x := to"))
        t.check(tot.items.first?.label == "total" && tot.items.first?.detail == "temporary", "temporaries")
        let co = complete(inMethod("x := co"))
        t.check(co.items.first?.label == "count" && co.items.first?.detail == "instance variable", "instance variables of the class being edited")
        t.check(labels(inMethod("x := Sh")).contains("Shared"), "class variables")
        let blk = complete(inMethod("#(1 2) do: [:each | | sq | sq := ea"))
        t.check(blk.items.first?.label == "each" && labels(inMethod("#(1 2) do: [:each | | sq | x := s")).contains("sq"), "block parameters and block temporaries")
        let selfSel = complete(inMethod("self incr"))
        t.check(selfSel.items.contains { $0.label == "increment" && $0.detail == "defined in this class" }, "self: methods defined in the editor text (not accepted yet)",
                "\(selfSel.request?.receiver.summary ?? "?"): \(selfSel.items.prefix(4).map { $0.label + " / " + $0.detail })")
        t.check(labels(inMethod("self descr")).contains("description") && labels(inMethod("super ini")).contains("init"), "self and super: methods inherited from the superclass (NSObject)")
        let classSide = body.replacingOccurrences(of: "c := self new.", with: "c := self new. self start‸")
        t.check(labels(classSide).contains("startingAt:") && !labels(classSide).contains("increment"), "class-side method: self is the class")
        t.check(labels(inMethod("amount ")).contains("printString") && complete(inMethod("amount ")).request?.receiver.isKnown == false, "an argument's class is not known")
        t.check(!labels(body + "x := co").contains("count"), "instance variables are not offered outside the class")
        // Filed in: inherited slots and Smalltalk methods come from the running class.
        ev(t, counterSource + "NSObject subclass: EdUser [ | counter | use [ ^ counter ] ]. EdCounter subclass: EdSub [ | extra | more [ ^ extra ] ]. edCounter := EdCounter new.")
        let sub = "EdCounter subclass: EdSub [ | extra | more [ ^ co‸ ] ]"
        t.check(labels(sub).contains("count"), "inherited instance variables of a superclass defined in Smalltalk")
        let live = complete("edCounter incr")
        t.check(live.items.contains { $0.label == "increment" && $0.detail == "EdCounter (Smalltalk)" }, "Smalltalk-defined methods of a live object",
                "\(live.items.prefix(3).map { $0.label + " / " + $0.detail })")
        t.check(labels("EdCounter startingA").contains("startingAt:") && labels("x := EdCo").contains("EdCounter"), "Smalltalk class methods and Smalltalk class names")
        t.check(complete("edCounter add").items.first { $0.label == "add:times:" }?.insertion == "add: ‹value› times: ‹value›", "placeholders for Smalltalk keyword methods")
    }

    // MARK: completion list

    static func editorCompletionUI(_ t: STSelfTest) {
        guard waitForIndex(t) else { return }
        ev(t, "edArr := NSMutableArray new. edDict := NSMutableDictionary new.")
        let ws = workspace(t, "\"Completion: Esc or ⌃Space\"\nlist := NSMutableA")
        let ed = ws.editor
        ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
        key(ws.window, escKey, "\u{1b}")
        t.pump(0.1)
        t.check(ed.isCompletionVisible && ed.completionLabels.prefix(3) == ["NSMutableAffineTransform", "NSMutableArray", "NSMutableAttributedString"], "Esc opens the completion list", "\(ed.completionLabels.prefix(4))")
        t.check(ed.completionWindow?.isVisible == true && ed.completionWindow?.parent === ws.window, "the list is a child window of the editor window")
        let caret = ed.firstRect(forCharacterRange: NSRange(location: (ed.string as NSString).range(of: "NSMutableA").location, length: 0), actualRange: nil)
        if let f = ed.completionWindow?.frame {
            t.check(abs(f.maxY - (caret.minY - 3)) < 1.5 && abs(f.minX - (caret.minX - 8)) < 1.5, "it sits right under the word being completed", "list \(f), word at \(caret)")
        }
        t.snapshot(ws.window, "editor-completion-window")
        t.snapshot(ed.completionWindow, "editor-completion-list")
        // Arrows move; typing narrows the list; Return accepts.
        key(ws.window, downKey, "\u{F701}")
        let second = ed.completionSelectedLabel
        key(ws.window, upKey, "\u{F700}")
        t.check(second == "NSMutableArray" && ed.completionSelectedLabel == "NSMutableAffineTransform", "Down and Up move the selection", "\(second ?? "nil")")
        let before = ed.completionLabels.count
        key(ws.window, 0, "r")
        t.pump(0.05)
        t.check(ed.string.hasSuffix("NSMutableAr") && ed.isCompletionVisible && ed.completionLabels.count < before && ed.completionLabels.first == "NSMutableArray",
                "typing a key goes to the editor and narrows the list", "'\(ed.string.suffix(16))' \(ed.completionLabels.prefix(3))")
        key(ws.window, returnKey, "\r")
        t.check(!ed.isCompletionVisible && ed.string.hasSuffix("list := NSMutableArray"), "Return inserts the selected candidate", ed.string)
        // A keyword selector: placeholders, typing replaces the first, Tab goes to the next.
        ed.insertText(" new.\nedDict setObject", replacementRange: ed.selectedRange())
        key(ws.window, spaceKey, " ", mods: .control)
        t.pump(0.05)
        t.check(ed.isCompletionVisible && ed.completionLabels.contains("setObject:forKey:"), "⌃Space opens the list too", "\(ed.completionLabels.prefix(4))")
        t.snapshot(ed.completionWindow, "editor-completion-selectors")
        key(ws.window, tabKey, "\t")
        t.check(ed.string.hasSuffix("edDict setObject: ‹object› forKey: ‹key›") && selectedText(ed) == "‹object›", "Tab accepts; the first placeholder is selected",
                "'\(ed.string.suffix(42))' selected '\(selectedText(ed))'")
        t.snapshot(ws.window, "editor-completion-placeholders")
        key(ws.window, 0, "4")
        key(ws.window, 0, "2")
        key(ws.window, tabKey, "\t")
        t.check(selectedText(ed) == "‹key›", "Tab selects the next placeholder", "'\(selectedText(ed))'")
        key(ws.window, tabKey, "\t", mods: .shift)
        t.check(selectedText(ed) == "‹key›" && ed.string.hasSuffix("forKey: ‹key›"), "⇧Tab stays when there is no placeholder before")
        ed.insertText("#answer", replacementRange: ed.selectedRange())
        t.check(ed.string.hasSuffix("edDict setObject: 42 forKey: #answer"), "the completed statement", "'\(ed.string.suffix(40))'")
        let ev1 = ed.performDoIt()
        t.check(ev1?.error == nil && (ev(t, "edDict at: #answer") as? NSNumber)?.intValue == 42, "and it evaluates", ev1?.error?.report ?? "")
        // Tab without a placeholder is a tab; Esc with nothing to offer does not open a list.
        ed.insertText("\n", replacementRange: ed.selectedRange())
        key(ws.window, tabKey, "\t")
        t.check(ed.string.hasSuffix("\n\t"), "Tab inserts a tab when there is no placeholder")
        ed.insertText("zzqqxx", replacementRange: ed.selectedRange())
        key(ws.window, escKey, "\u{1b}")
        t.check(!ed.isCompletionVisible, "no list when nothing matches")
        // Esc closes an open list; moving the caret closes it; undo removes a completion in one step.
        ed.insertText("\nedArr addO", replacementRange: ed.selectedRange())
        ed.complete(nil)
        t.check(ed.isCompletionVisible && ed.completionLabels.contains("addObject:"), "the standard complete: action opens the list")
        key(ws.window, escKey, "\u{1b}")
        t.check(!ed.isCompletionVisible && ed.string.hasSuffix("edArr addO"), "Esc closes the list and changes nothing")
        ed.complete(nil)
        ed.setSelectedRange(NSRange(location: 3, length: 0))
        t.pump(0.1)
        t.check(!ed.isCompletionVisible, "moving the caret elsewhere closes the list")
        ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
        ed.undoManager?.removeAllActions()     // the selftest runs in one event: start a fresh undo stack
        ed.complete(nil)
        key(ws.window, returnKey, "\r")
        t.check(ed.string.hasSuffix("edArr addObject: ‹object›"), "accepted addObject:", "'\(ed.string.suffix(30))'")
        ed.undoManager?.undo()
        t.check(ed.string.hasSuffix("edArr addO"), "undo takes the completion back", "'\(ed.string.suffix(30))'")
        ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
        // Clicking a row accepts it.
        ed.complete(nil)
        if let panel = ed.completionWindow, ed.completionLabels.count >= 2 {
            let second = ed.completionLabels[1]
            let p = NSPoint(x: 80, y: panel.frame.height - 3 - 20 - 10)      // middle of the second row
            if let down = NSEvent.mouseEvent(with: .leftMouseDown, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                panel.sendEvent(down)
            }
            t.check(!ed.isCompletionVisible && ed.string.hasSuffix("edArr " + STCompletionEngine.insertion(for: second)), "clicking a row of the list inserts it",
                    "\(ed.string.suffix(40).debugDescription) (row: \(second)) visible \(ed.isCompletionVisible)")
            ed.undoManager?.undo()
            ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
        } else { t.fail("no list to click") }
        // Menu items.
        let st = NSApp.mainMenu?.item(withTitle: "Smalltalk")?.submenu
        let c = st?.item(withTitle: "Complete"), q = st?.item(withTitle: "Quick Help")
        t.check(c?.keyEquivalent == " " && c?.keyEquivalentModifierMask == [.control] && q?.keyEquivalent == "?" && q?.keyEquivalentModifierMask == [.control, .command],
                "Smalltalk menu has Complete (⌃Space) and Quick Help (⌃⌘?)")
        if let a = c?.action { t.check(ed.tryToPerform(a, with: nil) && ed.isCompletionVisible, "the Complete menu action reaches the editor") }
        ed.dismissCompletion()
        // The inspector's evaluation pane: self is the inspected object.
        let insp = STalk.shared.inspect(NSMutableArray(array: [1, 2]))
        t.pump(0.2)
        insp.evalView.insertText("self addO", replacementRange: insp.evalView.selectedRange())
        insp.window?.makeFirstResponder(insp.evalView)
        key(insp.window, escKey, "\u{1b}")
        t.check(insp.evalView.isCompletionVisible && insp.evalView.completionLabels.contains("addObject:"),
                "inspector: 'self' completes with the inspected object's class", "\(insp.evalView.completionLabels.prefix(4))")
        t.snapshot(insp.window, "editor-completion-inspector")
        insp.evalView.dismissCompletion()
    }

    // MARK: quick help

    static func help(_ text: String, at marker: String, selfObject: AnyObject? = nil) -> STQuickHelp? {
        let r = (text as NSString).range(of: marker)
        guard r.location != NSNotFound else { return nil }
        return STQuickHelpEngine.help(text: text, at: r.location + 1, selfObject: selfObject)
    }

    static func editorQuickHelp(_ t: STSelfTest) {
        guard waitForIndex(t) else { return }
        ev(t, counterSource + "edCounter := EdCounter new. edDict := NSMutableDictionary new.")
        // ObjC method with a known receiver.
        let h1 = help("edDict setObject: 1 forKey: #a", at: "forKey:")
        t.check(h1?.title == "setObject:forKey:" && h1?.subtitle == "message to an NSMutableDictionary",
                "keyword parts are joined; the receiver is a live workspace variable", "\(h1?.title ?? "nil") / \(h1?.subtitle ?? "")")
        t.check(h1?.plainText.contains("- (void)setObject:(id) forKey:(id)") == true && h1?.plainText.contains("Instance method declared by") == true,
                "decoded signature and declaring class", h1?.plainText ?? "nil")
        t.check(h1?.browseSelector == "setObject:forKey:" && h1?.appleSearchTerm == "setObject:forKey:", "browser and documentation targets")
        // Class method.
        let h2 = help("s := NSString stringWithFormat: 'x'", at: "stringWithFormat")
        t.check(h2?.plainText.contains("+ (id)stringWithFormat:(id)...") == true && h2?.plainText.contains("Class method declared by NSString") == true, "class method of a class name", h2?.plainText ?? "nil")
        // Nested keyword messages are separate.
        let h3 = help("edDict setObject: (edDict objectForKey: 1) forKey: 2", at: "objectForKey")
        t.check(h3?.title == "objectForKey:", "a keyword message in parentheses is its own message", h3?.title ?? "nil")
        // Unknown receiver: declaring classes from the index.
        let h4 = help("thing objectAtIndex: 0", at: "objectAtIndex")
        t.check(h4?.subtitle == "selector" && h4?.plainText.contains("- (id)objectAtIndex:(NSUInteger)") == true && h4?.plainText.contains("NSArray") == true,
                "unknown receiver: signatures grouped with the classes that declare them", h4?.plainText ?? "nil")
        // s-talk primitive.
        let h5 = help("#(1 2) do: [:x | x]", at: "do:")
        t.check(h5?.plainText.contains("s-talk primitive for:") == true && h5?.plainText.contains("Array") == true, "primitive: a one-line note with the receiver kinds", h5?.plainText ?? "nil")
        let h6 = help("3 + 4", at: "+")
        t.check(h6?.title == "+" && h6?.plainText.contains("Number") == true, "binary operators", h6?.plainText ?? "nil")
        // Smalltalk-defined method: location and first comment.
        let h7 = help("edCounter increment", at: "increment")
        t.check(h7?.plainText.contains("EdCounter >> increment") == true && h7?.plainText.contains("\"Adds the step to the count.\"") == true,
                "Smalltalk method: where it is defined and its first comment", h7?.plainText ?? "nil")
        // Classes.
        let h8 = help("NSMutableArray new", at: "NSMutableArray")
        t.check(h8?.subtitle == "Objective-C class" && h8?.plainText.contains("superclass chain: NSMutableArray → NSArray → NSObject") == true && h8?.browseClass == "NSMutableArray",
                "ObjC class: superclass chain", h8?.plainText ?? "nil")
        let h9 = help("EdCounter new", at: "EdCounter")
        t.check(h9?.subtitle == "class defined in Smalltalk" && h9?.plainText.contains("instance variables: count step") == true && h9?.plainText.contains("EdCounter → NSObject") == true,
                "Smalltalk class: marked as such, with its instance variables", h9?.plainText ?? "nil")
        // Variables.
        t.check(help("edCounter increment", at: "edCounter")?.plainText.contains("workspace variable\nHolds an instance of EdCounter.") == true, "workspace variable: the class of its value")
        t.check(help("self foo", at: "self", selfObject: NSMutableArray())?.subtitle == "pseudo-variable", "pseudo-variables")
        // In a class definition.
        let h10 = help(counterSource, at: "add: amount")
        t.check(h10?.title == "add:times:" && h10?.subtitle == "method defined here (EdCounter)", "a method header in a class body", "\(h10?.title ?? "nil") / \(h10?.subtitle ?? "")")
        let h11 = help(counterSource.replacingOccurrences(of: "increment [", with: "description ["), at: "description [")
        t.check(h11?.plainText.contains("- (id)description") == true && h11?.plainText.contains("this definition overrides it") == true, "a definition that overrides an ObjC method says so", h11?.plainText ?? "nil")
        t.check(help(counterSource, at: "amount * n")?.subtitle == "argument" && help(counterSource, at: "count := 0")?.subtitle == "instance variable of EdCounter", "arguments and instance variables")
        // Nothing to say.
        t.check(help("x := 42", at: "42") == nil && help("\"comment NSString\"", at: "NSString") == nil && help("zork := 1", at: "zork") == nil, "no help for literals, comments and unknown names")
        let none = help("edCounter frobnicateTheWidget", at: "frobnicate")
        t.check(none?.lines.count == 1 && none?.plainText.contains("no method or primitive") == true, "an unknown selector says that nothing is known", none?.plainText ?? "nil")
    }

    static func editorQuickHelpUI(_ t: STSelfTest) {
        guard waitForIndex(t) else { return }
        ev(t, counterSource + "edCounter := EdCounter new. edDict := NSMutableDictionary new.")
        let ws = workspace(t, "edDict setObject: 42 forKey: #answer.\nedCounter increment.\nNSMutableArray new.\n")
        let ed = ws.editor
        let ns = ed.string as NSString
        // ⌃⌘? as a key equivalent.
        ed.setSelectedRange(NSRange(location: ns.range(of: "forKey").location + 2, length: 0))
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.control, .command, .shift], timestamp: ProcessInfo.processInfo.systemUptime,
                                 windowNumber: ws.window?.windowNumber ?? 0, context: nil, characters: "?", charactersIgnoringModifiers: "?", isARepeat: false, keyCode: 44)
        let handled = e.map { ed.performKeyEquivalent(with: $0) } ?? false
        t.pump(0.3)
        t.check(handled && ed.quickHelpShown?.title == "setObject:forKey:", "⌃⌘? shows quick help for the selector at the caret", ed.quickHelpShown?.title ?? "not shown")
        t.check(ed.quickHelpButtonTitles == ["Open in Class Browser", "Search Apple Documentation"], "buttons", "\(ed.quickHelpButtonTitles)")
        snapshotWithFrame(t, ed.quickHelpWindow, "editor-quick-help-objc")
        var opened: URL? = nil
        ed.pressQuickHelpButton("Search Apple Documentation") { opened = $0 }
        t.check(opened?.absoluteString == "https://developer.apple.com/search/?q=setObject:forKey:", "Search Apple Documentation opens the search URL (only on click)", opened?.absoluteString ?? "nil")
        t.check(ed.quickHelpShown == nil, "the popover closes after a button")
        // Smalltalk method.
        ed.setSelectedRange(NSRange(location: ns.range(of: "increment").location + 3, length: 0))
        ed.showQuickHelp(nil)
        t.pump(0.3)
        t.check(ed.quickHelpShown?.plainText.contains("EdCounter >> increment") == true, "quick help for a Smalltalk method")
        snapshotWithFrame(t, ed.quickHelpWindow, "editor-quick-help-smalltalk")
        ed.dismissQuickHelp()
        // ⌥-click on a class name.
        let cr = ns.range(of: "NSMutableArray")
        if let lm = ed.layoutManager, let tc = ed.textContainer {
            var rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: NSRange(location: cr.location + 3, length: 1), actualCharacterRange: nil), in: tc)
            rect.origin.x += ed.textContainerOrigin.x; rect.origin.y += ed.textContainerOrigin.y
            let wp = ed.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            if let w = ws.window, let click = NSEvent.mouseEvent(with: .leftMouseDown, location: wp, modifierFlags: .option, timestamp: ProcessInfo.processInfo.systemUptime,
                                                                windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                ed.mouseDown(with: click)
            }
        }
        t.pump(0.3)
        t.check(ed.quickHelpShown?.title == "NSMutableArray" && ed.quickHelpShown?.subtitle == "Objective-C class", "⌥-click shows quick help for the class under the pointer",
                ed.quickHelpShown?.title ?? "not shown")
        snapshotWithFrame(t, ed.quickHelpWindow, "editor-quick-help-class")
        // Open in Class Browser.
        let before = STalk.shared.toolWindowControllers.count
        ed.pressQuickHelpButton("Open in Class Browser")
        let browser = STalk.shared.toolWindowControllers.compactMap { $0 as? ClassBrowserWindowController }.last
        t.check(STalk.shared.toolWindowControllers.count == before + 1 && browser != nil, "Open in Class Browser opens a browser")
        if let b = browser {
            t.wait(30) { b.isLoaded }
            t.pump(0.2)
            t.check(b.window?.title == "Class Browser — NSMutableArray", "on the class", b.window?.title ?? "")
        }
        // A method: the browser selects it.
        ed.setSelectedRange(NSRange(location: ns.range(of: "setObject").location + 2, length: 0))
        ed.showQuickHelp(nil)
        t.pump(0.2)
        ed.pressQuickHelpButton("Open in Class Browser")
        if let b = STalk.shared.toolWindowControllers.compactMap({ $0 as? ClassBrowserWindowController }).last {
            t.wait(30) { b.isLoaded }
            t.pump(0.3)
            t.check(b.detailText.contains("setObject:(id) forKey:(id)"), "for a method the browser shows that method", String(b.detailText.prefix(80)))
        }
        // Nothing under the caret: no popover.
        ed.setSelectedRange(NSRange(location: ns.range(of: "42").location + 1, length: 0))
        t.check(ed.quickHelp() == nil, "no quick help on a literal")
    }

    // MARK: highlighting

    static let highlightSample = """
    "A class with every kind of token."
    NSObject subclass: Sample [
        | count name |
        <protocol: NSCopying>
        init [ super init. count := 0. name := 'none'. ^ self ]
        bump: n by: m [ <types: 'q@:qq'> | t | t := n * m. count := count + t. ^ count ]
        Sample class >> make [ ^ self new ]
    ]
    Sample extend [ reset [ count := 0. ^ #done ] ]
    s := Sample new. s bump: 3 by: 16r1F; reset.
    d := #{ #a -> 1. 'b' -> $c }. a := #(1 2 #foo) , { 3.5e2. 4 }.
    a do: [:x | Transcript showCr: x printString , ' 日本語 😀'].

    """

    static func editorHighlightIncremental(_ t: STSelfTest) {
        let ws = workspace(t, highlightSample)
        let ed = ws.editor
        t.check(ed.highlightMismatch() == nil, "the initial text is coloured like a full pass", ed.highlightMismatch() ?? "")
        func colour(_ needle: String, _ offset: Int = 1) -> NSColor? {
            let r = (ed.string as NSString).range(of: needle)
            return r.location == NSNotFound ? nil : ed.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: r.location + offset, effectiveRange: nil) as? NSColor
        }
        // Setting the text programmatically colours it at once (no edit, no run-loop turn).
        ed.string = "\"set by code\" x := 'text' , #sym."
        t.check(colour("set by code") != nil && colour("'text'") != nil && colour("#sym") != nil && colour("set by code") != colour("'text'"),
                "string = ... is coloured immediately")
        t.check(ed.highlightMismatch() == nil, "and equals the full pass", ed.highlightMismatch() ?? "")
        ed.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 0), with: "'storage edit' ")
        t.pump(0.05)
        t.check(colour("storage edit") != nil && ed.highlightMismatch() == nil, "an edit of the text storage without didChangeText is coloured on the next run-loop turn", ed.highlightMismatch() ?? "")
        // A series of edits through the text view, each compared with the full pass.
        ed.string = highlightSample
        ed.undoManager?.removeAllActions()
        var failures: [String] = []
        var steps = 0
        func checkStep(_ what: String) {
            steps += 1
            if let m = ed.highlightMismatch(paintAll: false) { failures.append("\(what): \(m)") }
        }
        func find(_ s: String) -> NSRange { (ed.string as NSString).range(of: s) }
        func type(_ s: String, at loc: Int) {
            ed.setSelectedRange(NSRange(location: loc, length: 0))
            for ch in s { ed.insertText(String(ch), replacementRange: ed.selectedRange()); checkStep("typing \(String(ch).debugDescription)") }
        }
        func backspace(_ n: Int) { for _ in 0..<n { ed.deleteBackward(nil); checkStep("backspace") } }
        type(" \"note\" x := 'str' , #sym , 42.", at: NSMaxRange(find("count := 0.")))
        type("  newMethod: arg [ ^ arg ]\n", at: find("    Sample class >>").location)
        type("\"", at: find("init [").location)                    // unpaired quote: comments and code swap to the end
        backspace(1)
        type("'", at: find("bump:").location); backspace(1)         // unpaired string quote
        type("[", at: find("count := count + t").location)         // unbalanced bracket: the rest of the class loses its structure
        type("]", at: ed.selectedRange().location)
        ed.setSelectedRange(find("]\nSample extend")); ed.insertText("", replacementRange: NSRange(location: find("]\nSample extend").location, length: 1))
        checkStep("deleting the closing bracket of the class")
        ed.undoManager?.undo(); checkStep("undo")
        ed.undoManager?.redo(); checkStep("redo")
        ed.undoManager?.undo(); checkStep("undo again")
        let sub = find("subclass:")
        ed.insertText("subclas", replacementRange: sub); checkStep("breaking 'subclass:'")
        ed.insertText("subclass:", replacementRange: find("subclas")); checkStep("repairing it")
        ed.insertText("#(1 $a 'x' #[1 2])", replacementRange: find("#(1 2 #foo)")); checkStep("replacing a literal array")
        ed.insertText(highlightSample, replacementRange: NSRange(location: (ed.string as NSString).length, length: 0)); checkStep("pasting the sample at the end")
        ed.insertText("", replacementRange: NSRange(location: 10, length: 200)); checkStep("deleting 200 characters")
        ed.selectAll(nil); ed.insertText("x", replacementRange: ed.selectedRange()); checkStep("replacing everything")
        backspace(1)
        type("😀 'a' \"b\" 😀", at: 0)
        // Deterministic pseudo-random edits.
        ed.string = highlightSample
        var seed: UInt64 = 42
        func rnd(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return n <= 0 ? 0 : Int((seed >> 33) % UInt64(n)) }
        let pieces = ["'", "\"", "[", "]", "#", "$", "<", ">", "|", " ", "\n", ".", ":=", "^", "16r", "subclass:", " extend ", " class ", "foo", "at: ", "x [ ^ 1 ]", "😀", "#(", "‹x›"]
        for _ in 0..<250 {
            let ns = ed.string as NSString
            let loc = ns.length == 0 ? 0 : ns.rangeOfComposedCharacterSequence(at: rnd(ns.length)).location
            let len = rnd(3) == 0 ? ns.rangeOfComposedCharacterSequences(for: NSRange(location: loc, length: min(ns.length - loc, rnd(6)))).length : 0
            let piece = pieces[rnd(pieces.count)]
            ed.insertText(piece, replacementRange: NSRange(location: loc, length: len))
            checkStep("random edit \(loc)+\(len) -> \(piece.debugDescription)")
        }
        t.check(failures.isEmpty, "\(steps) edits (typing, deleting, undo, paste, random): the colours always equal a full pass", failures.prefix(3).joined(separator: " | "))
        t.check(ed.highlightMismatch(paintAll: true) == nil, "also for text that is not visible", ed.highlightMismatch() ?? "")
        // Each keystroke repaints a small range.
        ed.string = highlightSample
        let painted = ed.highlightPaintedCharacters
        type("abc", at: NSMaxRange(find("count := 0.")))
        let perKey = (ed.highlightPaintedCharacters - painted) / 3
        t.check(perKey < 60, "typing a letter repaints \(perKey) characters of \((ed.string as NSString).length)")
        ed.string = ""
        for ch in "😀 x := 1" { ed.insertText(String(ch), replacementRange: ed.selectedRange()) }
        let typedFont = ed.textStorage?.attribute(.font, at: 4, effectiveRange: nil) as? NSFont
        t.check(typedFont?.isFixedPitch == true, "text typed behind an emoji keeps the code font", typedFont?.fontName ?? "nil")
        ed.string = highlightSample
        let fonts = (0..<(ed.string as NSString).length).compactMap { ed.textStorage?.attribute(.font, at: $0, effectiveRange: nil) as? NSFont }
        t.check(fonts.filter { $0.isFixedPitch }.count >= fonts.count - 6, "the code font survives emoji and emptying the text", "\(Set(fonts.map { $0.fontName }))")
        t.snapshot(ws.window, "editor-highlight")
    }

    /// A class file of about `lines` lines.
    static func largeSource(lines: Int) -> String {
        var out = ""
        var n = 0
        var k = 0
        while n < lines {
            k += 1
            out += "\"Class \(k) of the large file.\"\nNSObject subclass: Large\(k) [\n    | items total name |\n"
            n += 3
            for m in 0..<6 {
                out += "    compute\(m): value with: other [\n        | sum |\n        sum := value + other * \(m + 1).\n"
                out += "        items do: [:each | sum := sum + (each at: \(m)) size].\n        name := 'item ' , sum printString. \"keep the name\"\n"
                out += "        ^ total := (total ifNil: [0]) + sum - 16r1F + #marker size\n    ]\n"
                n += 7
            }
            out += "]\n\n"
            n += 2
        }
        return out
    }

    static func editorHighlightLarge(_ t: STSelfTest) {
        let text = largeSource(lines: 5000)
        let lineCount = text.split(separator: "\n", omittingEmptySubsequences: false).count
        let ws = workspace(t, "")
        let ed = ws.editor
        let length = (text as NSString).length
        var t0 = Date()
        ed.string = text
        let loadMs = Date().timeIntervalSince(t0) * 1000
        t.pump(0.2)
        t.check(ed.highlightPaintedCharacters < length / 2 && ed.highlightMismatch(paintAll: false) == nil,
                "a large text (\(lineCount) lines, \(length) characters) is coloured where it is visible: \(ed.highlightPaintedCharacters) characters painted",
                ed.highlightMismatch(paintAll: false) ?? "")
        // Scrolling paints what comes into view.
        ed.scrollRangeToVisible(NSRange(location: length - 1, length: 0))
        t.pump(0.2)
        let lastQuote = (ed.string as NSString).range(of: "'item '", options: .backwards)
        let end = ed.layoutManager?.temporaryAttribute(.foregroundColor, atCharacterIndex: lastQuote.location + 1, effectiveRange: nil) as? NSColor
        t.check(end != nil && ed.highlightPaintedCharacters < length / 2, "scrolling to the end colours the end (\(ed.highlightPaintedCharacters) characters painted so far)")
        t.snapshot(ws.window, "editor-highlight-large-end")

        // Typing in the middle: incremental pass vs. the full pass that ran after every edit before.
        let mid = (ed.string as NSString).range(of: "sum := value + other", options: [], range: NSRange(location: length / 2, length: length / 2)).location
        ed.setSelectedRange(NSRange(location: mid, length: 0))
        ed.scrollRangeToVisible(NSRange(location: mid, length: 0))
        t.pump(0.2)
        let typed = "total := total + (items size * 2). "
        var hl0 = ed.highlightUpdateSeconds
        let painted0 = ed.highlightPaintedCharacters
        t0 = Date()
        for ch in typed { ed.insertText(String(ch), replacementRange: ed.selectedRange()); ws.window?.displayIfNeeded() }
        let keyMs = Date().timeIntervalSince(t0) * 1000 / Double(typed.count)
        let incMs = (ed.highlightUpdateSeconds - hl0) * 1000 / Double(typed.count)
        let paintedPerKey = (ed.highlightPaintedCharacters - painted0) / typed.count
        t.check(ed.highlightMismatch(paintAll: false) == nil, "typing in the middle of the large text keeps the colours right", ed.highlightMismatch(paintAll: false) ?? "")
        // Completion and quick help scan the whole text: their cost in the large file.
        STCompletionEngine.warmUp()
        t.wait(60) { STCompletionEngine.isIndexLoaded }
        ed.insertText("tot", replacementRange: ed.selectedRange())
        t0 = Date()
        let comp = STCompletionEngine.completions(text: ed.string, caret: ed.selectedRange().location)
        let compMs = Date().timeIntervalSince(t0) * 1000
        t0 = Date()
        let qh = ed.quickHelp(at: (ed.string as NSString).range(of: "printString", options: .backwards, range: NSRange(location: 0, length: mid)).location + 2)
        let helpMs = Date().timeIntervalSince(t0) * 1000
        t.check(comp.items.first?.label == "total" && compMs < 250 && qh?.title == "printString", String(format: "completion in the middle of the large text: %.0f ms (quick help %.0f ms)", compMs, helpMs),
                "\(comp.items.prefix(3).map { $0.label }) help \(qh?.title ?? "nil")")
        ed.insertText("", replacementRange: NSRange(location: ed.selectedRange().location - 3, length: 3))
        t0 = Date()
        let rounds = 5
        for _ in 0..<rounds { ed.highlightFullPass(); ws.window?.displayIfNeeded() }
        let fullMs = Date().timeIntervalSince(t0) * 1000 / Double(rounds)
        // An unpaired quote changes everything behind it: the worst case.
        hl0 = ed.highlightUpdateSeconds
        ed.insertText("'", replacementRange: ed.selectedRange())
        let quoteMs = (ed.highlightUpdateSeconds - hl0) * 1000
        t.check(ed.highlightMismatch(paintAll: false) == nil, "an unpaired quote in the middle recolours the rest correctly", ed.highlightMismatch(paintAll: false) ?? "")
        hl0 = ed.highlightUpdateSeconds
        ed.insertText("'", replacementRange: ed.selectedRange())
        let quote2Ms = (ed.highlightUpdateSeconds - hl0) * 1000
        let same = ed.highlightMismatch(paintAll: true) == nil
        t.check(same, "after closing the quote the whole text equals a full pass", ed.highlightMismatch() ?? "")
        t.log(String(format: "  measure editor-highlight-large: %d lines, %d characters; set text %.0f ms", lineCount, length, loadMs))
        t.log(String(format: "  measure editor-highlight-large: per keystroke %.2f ms in total (insert + highlight + display), of which incremental highlighting %.3f ms (%d characters repainted)",
                     keyMs, incMs, paintedPerKey))
        t.log(String(format: "  measure editor-highlight-large: the former full pass takes %.1f ms per edit (re-lex and recolour everything + display)", fullMs))
        t.log(String(format: "  measure editor-highlight-large: worst case, an unpaired quote: %.1f ms to open, %.1f ms to close (re-lex to the end, repaint the visible part)", quoteMs, quote2Ms))
        t.check(incMs * 20 < fullMs, String(format: "incremental highlighting per keystroke (%.3f ms) is at least 20 times cheaper than the full pass (%.1f ms)", incMs, fullMs))
    }

    // MARK: auto-indent and pairs

    /// The context menu of a code editor starts with Do it / Print it / Inspect it (and Quick Help).
    static func editorContextMenu(_ t: STSelfTest) {
        let ws = workspace(t, "3 + 4. 10 factorial")
        let ed = ws.editor
        ed.setSelectedRange(NSRange(location: 0, length: 5))            // "3 + 4"
        let rect = ed.firstRect(forCharacterRange: NSRange(location: 2, length: 1), actualRange: nil)
        let point = ws.window!.convertPoint(fromScreen: NSPoint(x: rect.midX, y: rect.midY))
        guard let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0,
                                             windowNumber: ws.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1),
              let menu = ed.menu(for: event) else { t.fail("no context menu"); return }
        let titles = menu.items.map { $0.isSeparatorItem ? "-" : $0.title }
        t.check(Array(titles.prefix(5)) == ["Do it", "Print it", "Inspect it", "-", "Quick Help"], "the context menu starts with the Smalltalk commands", "\(titles)")
        t.check(titles.count > 6 && titles[5] == "-" && titles.contains("Copy"), "followed by a separator and the standard text items", "\(titles)")
        t.check(ed.selectedRange() == NSRange(location: 0, length: 5), "a right click inside the selection keeps it", "\(ed.selectedRange())")
        let printIt = menu.items[1]
        t.check(printIt.target === ed && printIt.action == #selector(CodeTextView.printIt(_:)) && printIt.keyEquivalent == "p", "Print it targets the editor and shows its key")
        t.check(ed.validateMenuItem(printIt) || ed.responds(to: printIt.action!), "the command is available")
        _ = NSApp.sendAction(printIt.action!, to: printIt.target, from: printIt)
        t.check(ed.string.hasPrefix("3 + 4 7"), "choosing Print it prints the value of the selection", "'\(ed.string)'")
        // Asking again (the menu is rebuilt for every click) does not duplicate the commands.
        let again = ed.menu(for: event)?.items.filter { $0.title == "Do it" }.count
        t.check(again == 1, "the commands appear once", "\(String(describing: again))")
        // The project editor and the inspector pane use the same view class.
        t.check(menu.items[0].action == #selector(CodeTextView.doIt(_:)) && menu.items[2].action == #selector(CodeTextView.inspectIt(_:)), "Do it and Inspect it are wired to the editor")
        ws.window?.isDocumentEdited = false
    }

    static func editorIndentPairs(_ t: STSelfTest) {
        let ws = workspace(t, "Foo extend [\n    bar [\n        ^ (items collect: [:x | x * 2])")
        let ed = ws.editor
        ed.setSelectedRange(NSRange(location: (ed.string as NSString).length, length: 0))
        key(ws.window, returnKey, "\r")
        t.check(ed.string.hasSuffix("x * 2])\n        ") && ed.selectedRange().location == (ed.string as NSString).length, "Return keeps the indentation of the line",
                "'\(ed.string.suffix(12).debugDescription)'")
        ed.undoManager?.undo()
        t.check(ed.string.hasSuffix("x * 2])"), "one undo removes the new line and its indentation")
        ed.setSelectedRange(NSRange(location: 3, length: 0))
        key(ws.window, returnKey, "\r")
        t.check(ed.string.hasPrefix("Foo\n extend"), "no indentation to keep: a plain new line")
        ed.undoManager?.undo()
        // Bracket pair at the caret.
        let ns = ed.string as NSString
        func bg(_ i: Int) -> Bool { ed.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: i, effectiveRange: nil) != nil }
        ed.setSelectedRange(NSRange(location: ns.length, length: 0))       // behind the last ')'
        let open = ns.range(of: "(items").location
        t.check(ed.highlightedPair == [NSRange(location: open, length: 1), NSRange(location: ns.length - 1, length: 1)] && bg(open) && bg(ns.length - 1),
                "behind ')': it and its '(' are highlighted", "\(ed.highlightedPair)")
        t.snapshot(ws.window, "editor-bracket-pair")
        ed.setSelectedRange(NSRange(location: ns.range(of: "[:x").location, length: 0))   // in front of '['
        t.check(ed.highlightedPair == [NSRange(location: ns.range(of: "[:x").location, length: 1), NSRange(location: ns.length - 2, length: 1)] && !bg(open),
                "in front of '[': it and its ']' (the old pair is cleared)", "\(ed.highlightedPair)")
        ed.setSelectedRange(NSRange(location: ns.range(of: "bar [").location + 4, length: 0))
        t.check(ed.highlightedPair.isEmpty, "an unclosed bracket has no partner: nothing is highlighted", "\(ed.highlightedPair)")
        ed.setSelectedRange(NSRange(location: 1, length: 0))
        t.check(ed.highlightedPair.isEmpty && !bg(ns.length - 2), "no bracket at the caret: nothing is highlighted")
        // Quotes, and brackets inside strings do not count.
        ed.string = "x := 'a (b' , (y foo: \"c ]\" 1)."
        let s = ed.string as NSString
        ed.setSelectedRange(NSRange(location: s.range(of: "'a").location, length: 0))
        t.check(ed.highlightedPair == [NSRange(location: 5, length: 1), NSRange(location: 10, length: 1)], "a string's quotes pair up", "\(ed.highlightedPair)")
        ed.setSelectedRange(NSRange(location: s.length - 1, length: 0))
        t.check(ed.highlightedPair.first?.location == s.range(of: "(y").location, "brackets inside strings and comments are skipped", "\(ed.highlightedPair)")
        // Typing a closing bracket highlights its partner.
        ed.setSelectedRange(NSRange(location: s.length, length: 0))
        ed.insertText(" (1 + 2", replacementRange: ed.selectedRange())
        key(ws.window, 0, ")")
        t.check(ed.string.hasSuffix("(1 + 2)") && ed.highlightedPair.count == 2 && ed.highlightedPair[0].location == (ed.string as NSString).length - 7,
                "typing ')' highlights the matching '('", "\(ed.highlightedPair) in '\(ed.string)'")
    }

    // MARK: unsaved changes

    static func editorCloseConfirm(_ t: STSelfTest) {
        // Workspace.
        let ws = workspace(t, "3 + 4")
        var asked: [String] = []
        ws.closeConfirmation = { asked.append($0); return .cancel }
        t.check(!ws.hasUnsavedChanges, "a new workspace has no unsaved changes")
        ws.window?.performClose(nil)
        t.pump(0.1)
        t.check(asked.isEmpty && ws.window?.isVisible == false, "closing an unedited workspace does not ask")
        let ws2 = workspace(t, "3 + 4")
        ws2.closeConfirmation = { asked.append($0); return .cancel }
        ws2.editor.insertText(" * 2", replacementRange: NSRange(location: 5, length: 0))
        t.check(ws2.hasUnsavedChanges && ws2.window?.isDocumentEdited == true, "typing marks the workspace as edited")
        ws2.window?.performClose(nil)
        t.pump(0.1)
        t.check(asked.count == 1 && asked.first?.hasPrefix("Save changes to Workspace") == true && ws2.window?.isVisible == true, "closing asks; Cancel keeps the window", "\(asked)")
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("stalk-editor-close-\(ProcessInfo.processInfo.processIdentifier).st")
        t.check(ws2.save(to: url) && !ws2.hasUnsavedChanges, "saving clears the mark")
        ws2.editor.insertText(" - 1", replacementRange: NSRange(location: 9, length: 0))
        ws2.closeConfirmation = { asked.append($0); return .save }
        ws2.window?.performClose(nil)
        t.pump(0.1)
        let saved = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        t.check(asked.count == 2 && saved == "3 + 4 * 2 - 1" && ws2.window?.isVisible == false, "Save writes the file and closes", "'\(saved)' \(asked)")
        try? FileManager.default.removeItem(at: url)
        let ws3 = workspace(t, "")
        ws3.editor.insertText("temporary", replacementRange: NSRange(location: 0, length: 0))
        ws3.closeConfirmation = { asked.append($0); return .discard }
        ws3.window?.performClose(nil)
        t.pump(0.1)
        t.check(asked.count == 3 && ws3.window?.isVisible == false, "Don't Save closes without saving")

        // Project.
        let dir = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-editor-project-\(ProcessInfo.processInfo.processIdentifier)")
        try? FileManager.default.removeItem(atPath: dir)
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let fileA = (dir as NSString).appendingPathComponent("EdAlpha.st"), fileB = (dir as NSString).appendingPathComponent("EdBeta.st")
        try? "NSObject subclass: EdAlpha [ value [ ^ 1 ] ]\n".write(toFile: fileA, atomically: true, encoding: .utf8)
        try? "NSObject subclass: EdBeta [ value [ ^ 2 ] ]\n".write(toFile: fileB, atomically: true, encoding: .utf8)
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        var pasked: [String] = []
        pw.closeConfirmation = { pasked.append($0); return .cancel }
        pw.open(file: fileA, select: nil)
        pw.editor.insertText("10", replacementRange: (pw.editor.string as NSString).range(of: "1"))
        pw.open(file: fileB, select: nil)
        pw.editor.insertText("20", replacementRange: (pw.editor.string as NSString).range(of: "2"))
        t.check(pw.unsavedFiles.count == 2, "two files with unaccepted edits", "\(pw.unsavedFiles)")
        pw.window?.performClose(nil)
        t.pump(0.1)
        t.check(pasked == ["Accept changes to 2 files?"] && pw.window?.isVisible == true, "closing the project window asks; Cancel keeps it", "\(pasked)")
        pw.closeConfirmation = { pasked.append($0); return .save }
        pw.window?.performClose(nil)
        t.pump(0.2)
        let a = (try? String(contentsOfFile: fileA, encoding: .utf8)) ?? "", b = (try? String(contentsOfFile: fileB, encoding: .utf8)) ?? ""
        t.check(a.contains("^ 10") && b.contains("^ 20") && pw.window?.isVisible == false, "Accept saves every edited file and closes", "\(a) \(b)")
        t.check((ev(t, "EdAlpha new value + EdBeta new value") as? NSNumber)?.intValue == 30, "and files them in")
        try? FileManager.default.removeItem(atPath: dir)
    }
}
