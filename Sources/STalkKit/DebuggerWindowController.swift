import AppKit
import STalkCore

/// One debugger window for one pause (STAGE6-DEBUGGER-DESIGN 5.1): commands on top, frames and the source of the
/// selected frame, its variables and an evaluation pane in the frame's context. Closing the window terminates.
@MainActor
public final class DebuggerWindowController: NSWindowController, NSWindowDelegate, CodeEvaluationHost {
    public let pause: STPause
    private unowned let session: STDebuggerSession
    /// The command chosen (nil while waiting).
    public private(set) var command: STDebugCommand?

    public let proceedButton = NSButton(title: "Proceed", target: nil, action: nil)
    public let restartButton = NSButton(title: "Restart", target: nil, action: nil)
    public let returnButton = NSButton(title: "Return…", target: nil, action: nil)
    public let terminateButton = NSButton(title: "Terminate", target: nil, action: nil)
    public let intoButton = NSButton(title: "Into", target: nil, action: nil)
    public let overButton = NSButton(title: "Over", target: nil, action: nil)
    public let outButton = NSButton(title: "Out", target: nil, action: nil)
    public let editorButton = NSButton(title: "Open in Editor", target: nil, action: nil)
    public let statusLabel = NSTextField(labelWithString: "")
    public let supersededLabel = NSTextField(labelWithString: "A newer debugger window is open. Finish it first.")
    public let framesTable = NSTableView()
    public let sourceView: CodeTextView
    public let variablesTable = NSTableView()
    public let evalView: CodeTextView
    public let evalStatus = NSTextField(labelWithString: "")
    /// The Return… sheet while it is shown.
    public private(set) var returnSheet: DebuggerReturnSheet?

    var variables: [STDebugVariable] = []
    private var commandButtons: [NSButton] { [proceedButton, restartButton, returnButton, terminateButton, intoButton, overButton, outButton] }

    init(session: STDebuggerSession, pause: STPause) {
        self.session = session
        self.pause = pause
        let (sourceScroll, sv) = CodeTextView.make()
        sourceView = sv
        let (evalScroll, ev) = CodeTextView.make()
        evalView = ev
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 920, height: 660),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Debugger — " + pause.summary
        window.minSize = NSSize(width: 560, height: 380)
        super.init(window: window)
        window.delegate = self
        window.isReleasedWhenClosed = false
        sourceView.isEditable = false
        sourceView.codeName = "Debugger"
        evalView.codeName = "Debugger"
        evalView.host = self
        evalView.customEvaluator = { [weak self] text, compiled in
            guard let f = self?.selectedFrame else { throw DebuggerWindowController.noFrame() }
            defer { DispatchQueue.main.async { self?.reloadVariables() } }
            return try f.evaluate(text, compiled: compiled)
        }
        buildLayout(sourceScroll: sourceScroll, evalScroll: evalScroll)
        framesTable.reloadData()
        if !pause.frames.isEmpty { framesTable.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false) }
        frameSelectionChanged()
        updateButtons()
        window.center()
        if let w = session.windows.last?.window, w.isVisible {
            window.setFrameTopLeftPoint(NSPoint(x: w.frame.minX + 24, y: w.frame.maxY - 24))
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    static func noFrame() -> STError {
        let e = STRuntimeError()
        e.messageText = "no frame is selected"
        return e
    }

    // MARK: layout

    private func buildLayout(sourceScroll: NSScrollView, evalScroll: NSScrollView) {
        guard let window = window else { return }
        for (b, sel) in [(proceedButton, #selector(proceedCommand(_:))), (restartButton, #selector(restartCommand(_:))),
                         (returnButton, #selector(returnCommand(_:))), (terminateButton, #selector(terminateCommand(_:))),
                         (intoButton, #selector(stepIntoCommand(_:))), (overButton, #selector(stepOverCommand(_:))),
                         (outButton, #selector(stepOutCommand(_:))), (editorButton, #selector(openInEditor(_:)))] {
            b.target = self
            b.action = sel
            b.bezelStyle = .rounded
            b.controlSize = .regular
        }
        proceedButton.toolTip = "Continue: an error is reported as without the debugger (⌘↩)"
        restartButton.toolTip = "Run the selected frame again from its start (⌘⇧R; with ⌥: and stop at its first statement)"
        returnButton.toolTip = "Make the selected frame answer a value"
        terminateButton.toolTip = "Stop the evaluation without reporting an error"
        intoButton.toolTip = "Step into (⌘⇧I)"
        overButton.toolTip = "Step over (⌘⇧J)"
        outButton.toolTip = "Step out (⌘⇧U)"
        func sep() -> NSView { let b = NSBox(); b.boxType = .separator; b.widthAnchor.constraint(equalToConstant: 1).isActive = true; return b }
        let bar = NSStackView(views: [proceedButton, restartButton, returnButton, terminateButton, sep(), intoButton, overButton, outButton, sep(), editorButton, NSView()])
        bar.orientation = .horizontal
        bar.spacing = 6
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 4, right: 10)

        statusLabel.stringValue = pause.summary
        statusLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        statusLabel.textColor = pause.error != nil ? .systemRed : .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusLabel.toolTip = pause.error?.report ?? pause.summary
        supersededLabel.textColor = .systemOrange
        supersededLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        supersededLabel.isHidden = true
        let status = NSStackView(views: [statusLabel, NSView(), supersededLabel])
        status.orientation = .horizontal
        status.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 6, right: 12)

        configureTable(framesTable, columns: [("frame", "Frames", 260)])
        configureTable(variablesTable, columns: [("name", "Variable", 120), ("value", "Value", 170)])
        variablesTable.doubleAction = #selector(inspectVariable(_:))
        sourceScroll.borderType = .noBorder
        evalScroll.borderType = .noBorder

        let evalHint = NSTextField(labelWithString: "Evaluate in the selected frame (self and its variables): ⌘D Do it, ⌘P Print it, ⌘I Inspect it")
        evalHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        evalHint.textColor = .secondaryLabelColor
        evalHint.lineBreakMode = .byTruncatingTail
        evalHint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        evalStatus.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        evalStatus.textColor = .systemRed
        evalStatus.lineBreakMode = .byTruncatingTail
        evalStatus.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let evalPane = NSStackView(views: [evalHint, evalScroll, evalStatus])
        evalPane.orientation = .vertical
        evalPane.alignment = .leading
        evalPane.spacing = 3
        evalPane.edgeInsets = NSEdgeInsets(top: 4, left: 6, bottom: 4, right: 4)
        for v in [evalHint, evalScroll, evalStatus] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.widthAnchor.constraint(equalTo: evalPane.widthAnchor, constant: -10).isActive = true
        }
        evalScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        // The split view sizes its subviews by frame: give it a plain container around the stack view.
        let evalBox = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 240))
        evalPane.translatesAutoresizingMaskIntoConstraints = false
        evalBox.addSubview(evalPane)
        NSLayoutConstraint.activate([
            evalPane.leadingAnchor.constraint(equalTo: evalBox.leadingAnchor), evalPane.trailingAnchor.constraint(equalTo: evalBox.trailingAnchor),
            evalPane.topAnchor.constraint(equalTo: evalBox.topAnchor), evalPane.bottomAnchor.constraint(equalTo: evalBox.bottomAnchor),
        ])
        let top = split(vertical: true, [scrolled(framesTable), sourceScroll])
        let bottom = split(vertical: true, [scrolled(variablesTable), evalBox])
        let main = split(vertical: false, [top, bottom])

        let content = WindowBackgroundView(frame: window.contentLayoutRect)
        window.contentView = content
        for v in [bar, status, main] {
            v.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(v)
        }
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: content.topAnchor),
            bar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            status.topAnchor.constraint(equalTo: bar.bottomAnchor),
            status.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            status.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            main.topAnchor.constraint(equalTo: status.bottomAnchor),
            main.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            main.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        main.setPosition(main.bounds.height * 0.56, ofDividerAt: 0)
        top.setPosition(270, ofDividerAt: 0)
        bottom.setPosition(320, ofDividerAt: 0)
        content.layoutSubtreeIfNeeded()
        framesTable.sizeLastColumnToFit()
        variablesTable.sizeLastColumnToFit()
    }

    private func configureTable(_ t: NSTableView, columns: [(String, String, CGFloat)]) {
        for (id, title, width) in columns {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            c.title = title
            c.width = width
            c.minWidth = 50
            c.resizingMask = [.userResizingMask, .autoresizingMask]
            t.addTableColumn(c)
        }
        t.dataSource = self
        t.delegate = self
        t.target = self
        t.style = .fullWidth
        t.rowSizeStyle = .small
        t.usesAlternatingRowBackgroundColors = true
        t.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
    }

    private func scrolled(_ t: NSTableView) -> NSScrollView {
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        sv.documentView = t
        sv.hasVerticalScroller = true
        sv.autohidesScrollers = true
        sv.borderType = .noBorder
        return sv
    }

    private func split(vertical: Bool, _ views: [NSView]) -> NSSplitView {
        let s = NSSplitView(frame: NSRect(x: 0, y: 0, width: 900, height: 600))
        s.isVertical = vertical
        s.dividerStyle = .thin
        for v in views { s.addArrangedSubview(v) }
        s.setHoldingPriority(.defaultLow + 1, forSubviewAt: 0)
        s.setHoldingPriority(.defaultLow - 1, forSubviewAt: 1)
        return s
    }

    // MARK: state

    /// True while a newer pause is open: this window's commands are disabled.
    public var superseded = false {
        didSet {
            supersededLabel.isHidden = !superseded
            updateButtons()
        }
    }

    /// Commands can be chosen (not superseded, not already answered).
    public var canCommand: Bool { command == nil && !superseded }

    public var selectedFrame: STDebugFrame? {
        let r = framesTable.selectedRow
        return r >= 0 && r < pause.frames.count ? pause.frames[r] : nil
    }

    public func selectFrame(_ index: Int) {
        framesTable.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        frameSelectionChanged()
    }

    func updateButtons() {
        let ok = canCommand
        for b in commandButtons { b.isEnabled = ok }
        for b in [intoButton, overButton, outButton] { b.isEnabled = ok && pause.canResume }
        let hasFrame = selectedFrame != nil
        restartButton.isEnabled = ok && hasFrame
        returnButton.isEnabled = ok && hasFrame
        editorButton.isEnabled = selectedFrame?.method != nil
    }

    func frameSelectionChanged() {
        showSource()
        reloadVariables()
        evalStatus.stringValue = ""
        updateButtons()
    }

    /// The source of the selected frame with the executing range highlighted.
    public private(set) var highlightedRange: NSRange?

    private func showSource() {
        guard let f = selectedFrame else { sourceView.string = ""; highlightedRange = nil; return }
        let text = f.source.text(0, f.source.count)
        if sourceView.string != text { sourceView.string = text; sourceView.highlightNow() }
        let ts = sourceView.textStorage!
        ts.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: ts.length))
        var r = f.range
        r.location = min(r.location, ts.length)
        r.length = min(max(r.length, 1), ts.length - r.location)
        ts.addAttribute(.backgroundColor, value: DebuggerWindowController.highlightColor, range: r)
        highlightedRange = r
        sourceView.scrollRangeToVisible(r)
    }

    static let highlightColor = NSColor(name: "debuggerHighlight") { app in
        app.bestMatch(from: [.darkAqua]) == .darkAqua ? NSColor.systemYellow.withAlphaComponent(0.42) : NSColor.systemYellow.withAlphaComponent(0.45)
    }

    // MARK: commands

    /// Records the command; the nested event loop returns it to the interpreter.
    public func finish(_ c: STDebugCommand) {
        guard command == nil else { return }
        command = c
        for b in commandButtons { b.isEnabled = false }
        session.wake()
    }

    @objc public func proceedCommand(_ sender: Any?) { if canCommand { finish(.proceed) } }
    @objc public func terminateCommand(_ sender: Any?) { if canCommand { finish(.terminate) } }
    @objc public func stepIntoCommand(_ sender: Any?) { if canCommand && pause.canResume { finish(.stepInto) } }
    @objc public func stepOverCommand(_ sender: Any?) { if canCommand && pause.canResume { finish(.stepOver) } }
    @objc public func stepOutCommand(_ sender: Any?) { if canCommand && pause.canResume { finish(.stepOut) } }

    @objc public func restartCommand(_ sender: Any?) {
        let thenStep = NSApp.currentEvent?.modifierFlags.contains(.option) ?? false
        restart(thenStep: thenStep)
    }

    @objc public func restartAndStepCommand(_ sender: Any?) { restart(thenStep: true) }

    public func restart(thenStep: Bool) {
        guard canCommand, let f = selectedFrame else { return }
        finish(.restart(f, thenStep: thenStep))
    }

    /// Asks for an expression (a sheet), evaluates it in the selected frame and returns its value from that frame.
    @objc public func returnCommand(_ sender: Any?) {
        guard canCommand, selectedFrame != nil, returnSheet == nil, let w = window else { return }
        let sheet = DebuggerReturnSheet(frameName: selectedFrame!.name) { [weak self] text in self?.returnSheetDone(text) }
        returnSheet = sheet
        w.beginSheet(sheet.window) { _ in }
    }

    private func returnSheetDone(_ text: String?) {
        guard let sheet = returnSheet else { return }
        window?.endSheet(sheet.window)
        returnSheet = nil
        guard let t = text else { return }
        returnValue(expression: t)
    }

    /// Evaluates `expression` in the selected frame and returns the value from it (errors are shown, nothing returns).
    public func returnValue(expression: String) {
        guard canCommand, let f = selectedFrame else { return }
        do {
            let v = try f.evaluate(expression.isEmpty ? "nil" : expression)
            finish(.returnValue(f, v))
        } catch is STTerminated {
            return
        } catch let e as STError {
            evalStatus.stringValue = e.fullDescription
        } catch {
            evalStatus.stringValue = "\(error)"
        }
    }

    /// Opens the method of the selected frame in the project editor (or the class browser for workspace classes).
    @objc public func openInEditor(_ sender: Any?) {
        guard let m = selectedFrame?.method else { NSSound.beep(); return }
        if let file = m.file {
            STalk.shared.openFile(file, select: m.utf16Range)
        } else {
            STalk.shared.browse(m.isClassSide ? nil : selectedFrame?.receiver)
        }
    }

    public func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(stepIntoCommand(_:)), #selector(stepOverCommand(_:)), #selector(stepOutCommand(_:)): return canCommand && pause.canResume
        case #selector(restartCommand(_:)), #selector(restartAndStepCommand(_:)), #selector(returnCommand(_:)): return canCommand && selectedFrame != nil
        case #selector(proceedCommand(_:)), #selector(terminateCommand(_:)): return canCommand
        case #selector(openInEditor(_:)): return selectedFrame?.method != nil
        default: return true
        }
    }

    // MARK: window

    public func windowWillClose(_ notification: Notification) {
        if command == nil {
            if superseded, let newest = session.windows.last { newest.finish(.terminate) }
            command = .terminate
            session.wake()
        }
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        // An older window cannot be closed while a newer pause waits (its stack is underneath).
        if superseded { NSSound.beep(); return false }
        return true
    }

    func closeAfterCommand() {
        if let s = returnSheet { window?.endSheet(s.window); returnSheet = nil }
        window?.delegate = nil
        window?.orderOut(nil)
        window?.close()
    }

    // MARK: CodeEvaluationHost

    public var evaluationReceiver: AnyObject? { selectedFrame?.receiver }

    public func codeView(_ view: CodeTextView, didFail error: STError) {
        evalStatus.stringValue = error.fullDescription
        evalStatus.toolTip = error.report
    }

    public func codeView(_ view: CodeTextView, inspect value: AnyObject?) { STalk.shared.inspect(value) }

    @objc public func doIt(_ sender: Any?) { evalStatus.stringValue = ""; evalView.doIt(sender) }
    @objc public func printIt(_ sender: Any?) { evalStatus.stringValue = ""; evalView.printIt(sender) }
    @objc public func inspectIt(_ sender: Any?) { evalView.inspectIt(sender) }
}
