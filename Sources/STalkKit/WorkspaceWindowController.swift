import AppKit
import STalkCore
import UniformTypeIdentifiers

/// Workspace: code editor on top, Transcript / error pane below.
@MainActor
public final class WorkspaceWindowController: NSWindowController, NSWindowDelegate, CodeEvaluationHost {
    public let editor: CodeTextView
    public let output: OutputView
    private let split = NSSplitView()
    private unowned let stalk: STalk
    public private(set) var fileURL: URL?
    private static var count = 0
    /// Replaces the "save changes?" alert when closing (tests).
    public var closeConfirmation: ((String) -> STCloseChoice)?
    /// True when the text was edited since it was created, opened or saved.
    public var hasUnsavedChanges: Bool { window?.isDocumentEdited ?? false }

    init(stalk: STalk, text: String) {
        self.stalk = stalk
        let (editorScroll, ed) = CodeTextView.make(text: text)
        let (outScroll, out) = OutputView.make()
        editor = ed
        output = out
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        WorkspaceWindowController.count += 1
        window.title = WorkspaceWindowController.count == 1 ? "Workspace" : "Workspace \(WorkspaceWindowController.count)"
        window.minSize = NSSize(width: 360, height: 260)
        window.tabbingMode = .preferred
        super.init(window: window)
        window.delegate = self
        editor.host = self

        // Lower pane: a small header bar above the output text.
        let header = NSTextField(labelWithString: "Transcript")
        header.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
        header.textColor = .secondaryLabelColor
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearOutput(_:)))
        clear.bezelStyle = .accessoryBarAction
        clear.controlSize = .small
        clear.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let bar = NSStackView(views: [header, NSView(), clear])
        bar.orientation = .horizontal
        bar.edgeInsets = NSEdgeInsets(top: 3, left: 8, bottom: 3, right: 6)
        let sep = NSBox()
        sep.boxType = .separator
        let lower = NSStackView(views: [bar, sep, outScroll])
        lower.orientation = .vertical
        lower.spacing = 0
        lower.alignment = .leading
        for v in [bar, sep, outScroll] { v.translatesAutoresizingMaskIntoConstraints = false; v.widthAnchor.constraint(equalTo: lower.widthAnchor).isActive = true }
        outScroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        split.isVertical = false
        split.dividerStyle = .thin
        split.autosaveName = "s-talk.workspace.split"
        split.addArrangedSubview(editorScroll)
        split.addArrangedSubview(lower)
        split.setHoldingPriority(.defaultLow - 1, forSubviewAt: 0)
        split.setHoldingPriority(.defaultLow + 1, forSubviewAt: 1)
        split.frame = window.contentLayoutRect
        split.autoresizingMask = [.width, .height]
        window.contentView = WindowBackgroundView(frame: window.contentLayoutRect)
        window.contentView!.addSubview(split)
        split.setPosition(window.contentLayoutRect.height * 0.64, ofDividerAt: 0)
        lower.heightAnchor.constraint(greaterThanOrEqualToConstant: 60).isActive = true
        editorScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80).isActive = true

        stalk.transcript.register(output)
        NotificationCenter.default.addObserver(forName: NSText.didChangeNotification, object: editor, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.window?.isDocumentEdited = true }
        }
        window.center()
        window.setFrameAutosaveName("")
        window.makeFirstResponder(editor)
    }

    /// Asks before closing a workspace with unsaved edits (Save / Don't Save / Cancel).
    public func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard hasUnsavedChanges, !editor.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return true }
        let name = fileURL?.lastPathComponent ?? sender.title
        switch CloseConfirmation.ask(message: "Save changes to \(name)?", informative: "Your changes will be lost if you don't save them.",
                                     saveTitle: fileURL == nil ? "Save…" : "Save", override: closeConfirmation) {
        case .discard: return true
        case .cancel: return false
        case .save:
            if let url = fileURL { return save(to: url) }
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: "st") ?? .plainText, .plainText]
            panel.nameFieldStringValue = "Workspace.st"
            guard panel.runModal() == .OK, let url = panel.url else { return false }
            return save(to: url)
        }
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: CodeEvaluationHost

    public var evaluationReceiver: AnyObject? { nil }

    public func codeView(_ view: CodeTextView, didFail error: STError) {
        output.append(error.report + "\n", style: .error)
    }

    public func codeView(_ view: CodeTextView, inspect value: AnyObject?) {
        stalk.inspect(value)
    }

    // MARK: actions (reached through the responder chain)

    @objc func clearOutput(_ sender: Any?) { output.clear() }

    @objc public func doIt(_ sender: Any?) { editor.doIt(sender) }
    @objc public func printIt(_ sender: Any?) { editor.printIt(sender) }
    @objc public func inspectIt(_ sender: Any?) { editor.inspectIt(sender) }

    @objc public func saveDocument(_ sender: Any?) {
        if let url = fileURL { save(to: url) } else { saveDocumentAs(sender) }
    }

    @objc public func saveDocumentAs(_ sender: Any?) {
        guard let w = window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "st") ?? .plainText, .plainText]
        panel.nameFieldStringValue = fileURL?.lastPathComponent ?? "Workspace.st"
        panel.beginSheetModal(for: w) { [weak self] r in
            MainActor.assumeIsolated {
                if r == .OK, let url = panel.url { self?.save(to: url) }
            }
        }
    }

    /// Writes the editor text (UTF-8). Errors are shown in the lower pane.
    @discardableResult
    public func save(to url: URL) -> Bool {
        do {
            try editor.string.write(to: url, atomically: true, encoding: .utf8)
            fileURL = url
            window?.title = url.lastPathComponent
            window?.representedURL = url
            window?.isDocumentEdited = false
            return true
        } catch {
            output.append("could not save \(url.path): \(error.localizedDescription)\n", style: .error)
            return false
        }
    }

    /// Replaces the editor text with a file's contents.
    @discardableResult
    public func load(from url: URL) -> Bool {
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            editor.string = text
            editor.highlightNow()
            editor.undoManager?.removeAllActions()
            fileURL = url
            window?.title = url.lastPathComponent
            window?.representedURL = url
            window?.isDocumentEdited = false
            return true
        } catch {
            output.append("could not open \(url.path): \(error.localizedDescription)\n", style: .error)
            return false
        }
    }
}
