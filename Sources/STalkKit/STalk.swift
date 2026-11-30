import AppKit
import STalkCore

/// Embedding API: one shared interpreter plus the s-talk tools (workspace, inspector, class browser).
///
///     STalk.shared.installMenu()
///     STalk.shared.setGlobal("model", value: myModel)
@MainActor
public final class STalk {
    public static let shared = STalk()

    /// The interpreter used by all tools. Main thread only.
    public let interpreter: STInterpreter
    /// Transcript output, callback errors and warnings, fanned out to workspaces and the Transcript window.
    public let transcript = TranscriptCenter()

    private var controllers: [NSWindowController] = []
    /// The debugger, once enabled (STalk+Debugger.swift).
    public internal(set) var debugger: STDebuggerSession?
    /// False in distributed apps (STalkRunner without --developer): the debugger never attaches.
    public var debuggerAllowed = true
    private var toolBridge: ToolBridge!
    private var transcriptWindow: TranscriptWindowController?

    private init() {
        interpreter = STInterpreter()
        toolBridge = ToolBridge()
        interpreter.tools = toolBridge
        STSDKCompletions.install()
        let center = transcript
        interpreter.transcriptOutput = { text in MainActor.assumeIsolated { center.post(text, style: .transcript) } }
        interpreter.errorHandler = { e in MainActor.assumeIsolated { center.postError(e) } }
        interpreter.warningHandler = { w in MainActor.assumeIsolated { center.post("warning: " + w + "\n", style: .warning) } }
        InterruptMonitor.install(interpreter)
        interpreter.debugOnError = STalk.debugOnErrorDefault
        interpreter.debuggerRequested = { MainActor.assumeIsolated { STalk.shared.attachDebuggerForScript() } }
        InspectorHooks.slots = { obj in STInterpreter.slotValues(of: obj).map { ($0.name, $0.value) } }
    }

    // MARK: documents

    /// Openers for non-source documents by file extension (STalkBuilder registers `stui`). Project windows list
    /// such files in their sidebar and open them with the opener.
    public var documentOpeners: [String: (String) -> Void] = [:]
    /// File ▸ New UI… (installed by STalkBuilder; the menu item is disabled without it).
    public var newUIHandler: (() -> Void)?
    /// Shows the Packages window of a project, selecting a package (installed by STalkPackagesUI; nil without it).
    public var packagesWindowOpener: ((ProjectWindowController, String?) -> Void)?

    // MARK: projects

    /// Open project windows.
    public var projectWindows: [ProjectWindowController] { controllers.compactMap { $0 as? ProjectWindowController } }

    /// Opens a directory of `.st` files as a project: loads it (definitions and statements, `main.st` last),
    /// watches it for changes and shows the project editor. An already open project is brought forward.
    @discardableResult
    public func openProject(_ path: String, load: Bool = true) -> ProjectWindowController {
        let root = (interpreter.absolutePathForTools(path) as NSString).resolvingSymlinksInPath
        if let p = projectWindows.first(where: { $0.project.root == root }) { p.showWindow(nil); return p }
        let project = STProject(root: root, interpreter: interpreter)
        let wc = ProjectWindowController(stalk: self, project: project)
        retain(wc)
        wc.showWindow(nil)
        if load { wc.loadProject() }
        project.startWatching()
        return wc
    }

    /// Opens the editor on a file (and selects a range); uses an open project containing it, or opens its
    /// directory as a project without loading it.
    @discardableResult
    public func openFile(_ path: String, select range: NSRange? = nil) -> ProjectWindowController {
        let full = (interpreter.absolutePathForTools(path) as NSString).resolvingSymlinksInPath
        let wc = projectWindows.first(where: { full.hasPrefix($0.project.root + "/") })
            ?? openProject((full as NSString).deletingLastPathComponent, load: false)
        wc.showWindow(nil)
        wc.open(file: full, select: range)
        return wc
    }

    /// Opens the editor on a file at a 1-based line and column (links in error panes).
    @discardableResult
    public func openLocation(file: String, line: Int, column: Int) -> ProjectWindowController {
        let wc = openFile(file)
        wc.select(line: line, column: column)
        return wc
    }

    /// Requests an interrupt of the running evaluation (Smalltalk ▸ Interrupt). Beeps when nothing runs.
    public func interrupt() {
        if interpreter.isEvaluating { interpreter.requestInterrupt() } else { NSSound.beep() }
    }

    // MARK: public API

    /// Opens a new workspace window.
    @discardableResult
    public func showWorkspace(text: String? = nil) -> WorkspaceWindowController {
        let wc = WorkspaceWindowController(stalk: self, text: text ?? "")
        retain(wc)
        wc.showWindow(nil)
        return wc
    }

    public func showWorkspace() { showWorkspace(text: nil) }

    /// Opens an inspector on an object. Preferred over `inspect(_: Any?)` for objects: converting an object to `Any`
    /// can send it `-class`, which a Smalltalk class may override (and fail in): here nothing is converted, and
    /// opening the tool never opens the debugger.
    @discardableResult
    public func inspect(_ object: AnyObject?) -> InspectorWindowController {
        interpreter.withoutDebugger {
            let wc = InspectorWindowController(stalk: self, object: object, raw: nil)
            retain(wc)
            wc.showWindow(nil)
            return wc
        }
    }

    /// Opens an inspector on any value (ObjC object, Swift object, collection, nil).
    @discardableResult
    public func inspect(_ object: Any?) -> InspectorWindowController {
        let wc = interpreter.withoutDebugger { InspectorWindowController(stalk: self, object: STalk.bridgeValue(object), raw: object) }
        retain(wc)
        interpreter.withoutDebugger { wc.showWindow(nil) }
        return wc
    }

    /// Opens the class browser on a class, or on the class of an object (nil: no selection).
    @discardableResult
    public func browse(_ classOrObject: Any? = nil) -> ClassBrowserWindowController {
        let wc = ClassBrowserWindowController(stalk: self)
        retain(wc)
        wc.showWindow(nil)
        if let o = STalk.bridgeValue(classOrObject) {
            let cls: AnyClass? = object_isClass(o) ? ((o as? AnyClass) ?? unsafeBitCast(o, to: AnyClass.self)) : object_getClass(o)
            if let c = cls { wc.select(classPointer: Unmanaged.passUnretained(c as AnyObject).toOpaque()) }
        }
        return wc
    }

    /// Opens (or brings forward) the Transcript window.
    public func showTranscript() {
        if transcriptWindow == nil {
            let wc = TranscriptWindowController(stalk: self)
            transcriptWindow = wc
            retain(wc)
        }
        transcriptWindow!.showWindow(nil)
    }

    /// Evaluates Smalltalk source and returns the value of the last statement. Throws STError.
    public func evaluate(_ source: String) throws -> Any? {
        try interpreter.evaluate(source, name: "evaluate")
    }

    /// Makes a value visible to Smalltalk under a global name (classes keep precedence only if not set).
    public func setGlobal(_ name: String, value: Any?) {
        interpreter.setGlobal(name, STalk.bridgeValue(value))
    }

    /// Adds an "s-talk" menu (Workspace / Class Browser / Transcript / Inspect App) to the app's main menu.
    public func installMenu() {
        let app = NSApplication.shared
        if app.mainMenu == nil { app.mainMenu = NSMenu(title: "Main Menu") }
        guard let main = app.mainMenu, main.item(withTitle: "s-talk") == nil else { return }
        let item = NSMenuItem(title: "s-talk", action: nil, keyEquivalent: "")
        item.submenu = STalkMenus.toolsMenu(title: "s-talk", includeInspectApp: true)
        let index = max(0, main.numberOfItems - (main.item(withTitle: "Help") != nil ? 1 : 0))
        main.insertItem(item, at: index)
    }

    /// Windows of the s-talk tools currently open.
    public var toolWindowControllers: [NSWindowController] { controllers }

    // MARK: internals

    /// Converts a Swift value to the object Smalltalk sees (classes and objects as themselves, values bridged).
    static func bridgeValue(_ v: Any?) -> AnyObject? {
        guard let v = v else { return nil }
        if case Optional<Any>.none = v { return nil }
        return v as AnyObject
    }

    /// Keeps a window controller of another library (e.g. the UI builder) alive until its window closes;
    /// it is listed in `toolWindowControllers`.
    public func adopt(_ wc: NSWindowController) { retain(wc) }

    func retain(_ wc: NSWindowController) {
        controllers.append(wc)
        guard let w = wc.window else { return }
        w.isReleasedWhenClosed = false
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self, weak wc] _ in
            MainActor.assumeIsolated {
                guard let self = self, let wc = wc else { return }
                // Defer the release: the window is still sending notifications.
                DispatchQueue.main.async {
                    self.controllers.removeAll { $0 === wc }
                    if wc === self.transcriptWindow { self.transcriptWindow = nil }
                }
            }
        }
    }
}

/// Connects `sys inspect:` / `sys browse:` / `sys showWorkspace` / `obj inspect` to the tools.
final class ToolBridge: STToolProvider {
    // Opening a tool on an object is not an evaluation of the user's code: bridging the value may send it
    // -class (overridable in Smalltalk), which must not open the debugger.
    func inspect(_ object: AnyObject?) { MainActor.assumeIsolated { STalk.shared.interpreter.withoutDebugger { _ = STalk.shared.inspect(object) } } }
    func browse(_ classOrObject: AnyObject?) { MainActor.assumeIsolated { STalk.shared.interpreter.withoutDebugger { _ = STalk.shared.browse(classOrObject) } } }
    func showWorkspace() { MainActor.assumeIsolated { STalk.shared.showWorkspace() } }
    func loadNib(_ path: String, owner: AnyObject?, interpreter: STInterpreter) throws -> AnyObject? {
        nonisolated(unsafe) var result: Result<NSArray, Error> = .success(NSArray())
        nonisolated(unsafe) let o = owner
        MainActor.assumeIsolated { result = Result { try NibLoader.load(path, owner: o, interpreter: interpreter) } }
        return try result.get()
    }
}
