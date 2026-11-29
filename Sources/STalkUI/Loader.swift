import AppKit
import STalkCore

/// A loaded `.stui` UI: the window, the views by id, the owner and the connections (kept alive here).
/// From Smalltalk: `ui window`, `ui at: 'label'`, `ui viewAt: 'table'`, `ui show`, `ui warnings`.
@objc(STUIInstance)
public final class STUIInstance: NSObject {
    @objc public let window: NSWindow
    @objc public let rootView: NSView
    @objc public private(set) var owner: AnyObject?
    public let document: STUIDocument
    public internal(set) var warnings: [String] = []
    var views: [String: NSView] = [:]
    var objects: [String: AnyObject] = [:]
    var sinks: [STUIEventSink] = []
    private var closeToken: NSObjectProtocol?

    /// Loaded UIs stay alive while their window is open (actions and outlets keep working without a variable).
    @MainActor static var live: [STUIInstance] = []

    init(window: NSWindow, rootView: NSView, owner: AnyObject?, document: STUIDocument) {
        self.window = window; self.rootView = rootView; self.owner = owner; self.document = document
        super.init()
    }

    @MainActor func keepAliveWhileOpen() {
        STUIInstance.live.append(self)
        closeToken = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self = self else { return }
                // Released after the close finishes (the window is still sending notifications).
                DispatchQueue.main.async { STUIInstance.live.removeAll { $0 === self } }
            }
        }
    }

    deinit { if let t = closeToken { NotificationCenter.default.removeObserver(t) } }

    /// The object for a node id: the view, or the component's primary object (TableView: the table; TextView: the
    /// text view; the root: the window). nil if there is no such id.
    @objc(at:) public func at(_ id: String) -> AnyObject? { objects[id] }
    /// The outermost view of a node (TableView/TextView: the scroll view).
    @objc(viewAt:) public func viewAt(_ id: String) -> NSView? { views[id] }
    @objc public var ids: [String] { document.root.allNodes.map { $0.id } }
    @objc(warnings) public var warningList: [String] { warnings }
    @objc public func show() { window.makeKeyAndOrderFront(nil) }
    /// Loaded UIs whose windows are open.
    @MainActor public static var open: [STUIInstance] { live }
    /// Closes the windows of all loaded UIs.
    @MainActor public static func closeAll() { for ui in live { ui.window.close() } }
    @objc public func close() { window.close() }
}

/// The runtime loader: `.stui` → real windows and views connected to an owner. Needs no builder.
@MainActor
public enum STUILoader {
    /// Reads and instantiates a file. Relative image paths resolve against the file's directory.
    public static func load(path: String, owner: AnyObject?, interpreter: STInterpreter?) throws -> STUIInstance {
        let doc = try STUIDocument.load(path: path)
        return try instantiate(doc, baseDirectory: (path as NSString).deletingLastPathComponent, owner: owner, interpreter: interpreter)
    }

    /// Builds the window for a document and connects it to the owner (nil: no connections).
    /// Problems that do not prevent building (unknown kinds, missing methods, …) become warnings.
    public static func instantiate(_ doc: STUIDocument, baseDirectory: String, owner: AnyObject?, interpreter: STInterpreter?) throws -> STUIInstance {
        let build = STUIBuild(context: STUIApplyContext(baseDirectory: baseDirectory, design: false))
        let root = try build.buildRoot(doc.root)
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if root.resizable { style.insert(.resizable) }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: root.designSize), styleMask: style, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = root.title
        window.contentView = root
        window.contentMinSize = root.minContentSize
        window.center()

        let ui = STUIInstance(window: window, rootView: root, owner: owner, document: doc)
        var warnings = build.warnings
        for (node, view) in build.pairs {
            ui.views[node.id] = view
            let comp = STUIRegistry.shared.component(node.kind)
            ui.objects[node.id] = node.isRoot ? window : (comp?.primaryObject(view) ?? view)
        }
        if let owner = owner {
            for (node, view) in build.pairs {
                guard let comp = STUIRegistry.shared.component(node.kind), !(view is STUIPlaceholderView) else { continue }
                connect(node, view, comp, ui: ui, owner: owner, interpreter: interpreter, warnings: &warnings)
            }
        }
        ui.warnings = warnings
        for w in warnings { interpreter?.warningHandler("\(doc.root.props["title"]?.string ?? "UI"): \(w)") }
        ui.keepAliveWhileOpen()
        return ui
    }

    static func connect(_ node: STUINode, _ view: NSView, _ comp: STUIComponent, ui: STUIInstance, owner: AnyObject,
                        interpreter: STInterpreter?, warnings: inout [String]) {
        let what = STUIBuild.describe(node)
        if let outlet = node.outlet {
            if comp.canBeOutlet, let obj = ui.objects[node.id] {
                if let err = setOutlet(owner, outlet, obj, interpreter) { warnings.append("\(what): outlet '\(outlet)' not set: \(err)") }
            } else {
                warnings.append("\(what) cannot be an outlet")
            }
        }
        func wire(_ ev: STUIEvent, _ sel: String) {
            if !(owner.responds?(to: NSSelectorFromString(sel)) ?? false) {
                warnings.append("\(what): the owner (\(String(describing: type(of: owner)))) has no method #\(sel) for \(ev.name == "action" ? "its action" : "event '\(ev.name)'")")
            }
            let arity = sel.filter { $0 == ":" }.count
            let sink = STUIEventSink { [weak ui] sender in
                guard let owner = ui?.owner else { return }
                let args = Array(([sender as AnyObject?] + [AnyObject?](repeating: nil, count: max(0, arity))).prefix(arity))
                if let I = interpreter {
                    I.callbackSend(owner, sel, args)
                } else {
                    NSApp.sendAction(NSSelectorFromString(sel), to: owner, from: sender)
                }
            }
            ui.sinks.append(sink)
            ev.connect(view, sink)
        }
        if let sel = node.action {
            if let ev = comp.action { wire(ev, sel) } else { warnings.append("\(what) has no action (action #\(sel) ignored)") }
        }
        for (name, sel) in node.events.sorted(by: { $0.key < $1.key }) {
            if let ev = comp.events.first(where: { $0.name == name }) { wire(ev, sel) } else {
                warnings.append("\(what) has no event '\(name)' (ignored)")
            }
        }
        comp.connectOwner?(view, owner)
    }

    /// Sets an outlet through KVC (Smalltalk slots answer to KVC); answers an error text or nil.
    static func setOutlet(_ owner: AnyObject, _ key: String, _ value: AnyObject, _ interpreter: STInterpreter?) -> String? {
        if let I = interpreter {
            // The failure becomes a load warning, so it must not open the debugger.
            do { _ = try I.withoutDebugger { try I.send(owner, "setValue:forKey:", [value, key as NSString]) }; return nil } catch let e as STError {
                return e.effectiveMessageText
            } catch { return "\(error)" }
        }
        let setter = NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")
        guard let o = owner as? NSObject, o.responds(to: setter) else { return "the owner has no setter for '\(key)'" }
        o.setValue(value, forKey: key)
        return nil
    }
}
