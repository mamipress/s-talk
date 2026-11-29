import AppKit
import STalkCore
import STalkKit
import STalkUI

/// Handler editing (double-click a component), Sync Outlets, and test mode.
extension BuilderWindowController {
    public struct HandlerResult {
        public let classFile: String
        public let selector: String
        public let createdFile: Bool
        public let insertedMethod: Bool
        public let addedSlots: [String]
        /// `<protocol:>` pragmas added to the owner class (a TableView needs its data source's method types).
        public let addedProtocols: [String]
        public let projectWindow: ProjectWindowController
    }

    /// Directory of the owner class file: the open project containing the `.stui`, else the `.stui`'s directory.
    var projectDirectory: String? {
        guard let p = uiDocument.path else { return nil }
        let full = (p as NSString).resolvingSymlinksInPath
        if let pw = STalk.shared.projectWindows.first(where: { full.hasPrefix($0.project.root + "/") }) { return pw.project.root }
        return (full as NSString).deletingLastPathComponent
    }

    /// The file defining the owner class: `<Owner>.st` in the project directory, else any `.st` file there that
    /// defines it; nil if none.
    func ownerClassFile(_ owner: String) -> String? {
        guard let dir = projectDirectory else { return nil }
        let direct = (dir as NSString).appendingPathComponent(owner + ".st")
        if FileManager.default.fileExists(atPath: direct) { return direct }
        for f in STInterpreter.sourceFiles(in: dir) {
            if let text = try? String(contentsOfFile: f, encoding: .utf8), OwnerSource.definedClasses(text)?.contains(owner) == true { return f }
        }
        return nil
    }

    func projectWindow(containing file: String) -> ProjectWindowController? {
        let full = (file as NSString).resolvingSymlinksInPath
        return STalk.shared.projectWindows.first { full.hasPrefix($0.project.root + "/") }
    }

    /// Protocols the owner must declare so that the methods the UI calls get the right types: the loader makes the
    /// owner the data source and delegate of every TableView.
    public var requiredProtocols: [String] {
        uiDocument.root.allNodes.contains { $0.kind == "TableView" } ? ["NSTableViewDataSource", "NSTableViewDelegate"] : []
    }

    /// Outlet names of the uiDocument in tree order.
    var outletNames: [String] {
        var seen: [String] = []
        for n in uiDocument.root.allNodes { if let o = n.outlet, !seen.contains(o) { seen.append(o) } }
        return seen
    }

    /// The Visual Basic gesture: makes sure the uiDocument has an owner class and the node a handler selector, that the
    /// owner's class file exists and has the method (a stub is inserted) and the outlet slots, then opens the project
    /// editor on the method. Answers nil (with a message in the status line) when something prevents it.
    @discardableResult
    public func editHandler(_ node: STUINode, event: String? = nil) -> HandlerResult? {
        guard uiDocument.path != nil, let dir = projectDirectory else {
            report("save the UI first: the owner class file is created next to it", error: true)
            return nil
        }
        let comp = STUIRegistry.shared.component(node.kind)
        guard let ev = event ?? (comp?.action != nil ? "action" : comp?.events.first?.name) else {
            report("\(node.kind) '\(node.id)' sends no events")
            NSSound.beep()
            return nil
        }
        let owner = uiDocument.doc.owner ?? defaultOwner
        if uiDocument.doc.owner == nil { uiDocument.setOwner(owner) }
        let current = ev == "action" ? node.action : node.events[ev]
        let selector = current ?? OwnerSource.defaultSelector(id: node.id, event: ev)
        if current == nil { uiDocument.setHandler(node, event: ev, selector) }
        let uiFile = (uiDocument.path! as NSString).lastPathComponent
        let comment = (ev == "action" ? "Action" : "Event '\(ev)'") + " of \(node.id) (\(node.kind)) in \(uiFile)."
        let existing = ownerClassFile(owner)
        let file = existing ?? (dir as NSString).appendingPathComponent(owner + ".st")
        var created = false, inserted = false
        var added: [String] = []
        var protocols: [String] = []
        if existing == nil {
            let text = OwnerSource.template(owner: owner, slots: outletNames, methods: [(selector, comment)], uiFile: uiFile, protocols: requiredProtocols)
            protocols = requiredProtocols
            do { try text.write(toFile: file, atomically: true, encoding: .utf8) } catch {
                report("could not create \(file): \(error.localizedDescription)", error: true)
                return nil
            }
            created = true; inserted = true; added = outletNames
        } else {
            if let pw = projectWindow(containing: file), pw.hasUnsavedChanges(file) {
                report("\((file as NSString).lastPathComponent) has unsaved changes in the project editor: Accept them first", error: true)
                return nil
            }
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { report("cannot read \(file)", error: true); return nil }
            do {
                let name = (file as NSString).lastPathComponent
                let (t1, a) = try OwnerSource.ensureSlots(text, className: owner, slots: outletNames, file: name)
                let (t2, i) = try OwnerSource.ensureMethod(t1, className: owner, selector: selector, comment: comment, file: name)
                let (t3, ps) = try OwnerSource.ensureProtocols(t2, className: owner, protocols: requiredProtocols, file: name)
                added = a; inserted = i; protocols = ps
                if t3 != text { try t3.write(toFile: file, atomically: true, encoding: .utf8) }
            } catch {
                report("\(error)", error: true)
                return nil
            }
        }
        let pw = STalk.shared.openFile(file)
        pw.fileChangedByTool(file)
        pw.selectMethod(selector, inFile: (file as NSString).lastPathComponent)
        pw.window?.makeKeyAndOrderFront(nil)
        report((created ? "created \((file as NSString).lastPathComponent) with " : inserted ? "added " : "opened ") + "#\(selector)"
               + (protocols.isEmpty || created ? "" : " and " + protocols.map { "<protocol: \($0)>" }.joined(separator: " ")))
        return HandlerResult(classFile: file, selector: selector, createdFile: created, insertedMethod: inserted, addedSlots: added,
                             addedProtocols: protocols, projectWindow: pw)
    }

    /// Adds the uiDocument's outlets as instance variables of the owner class (the file must exist). Answers the names
    /// added, or nil if nothing could be done.
    @discardableResult
    public func syncOutlets(quiet: Bool = false) -> [String]? {
        guard let owner = uiDocument.doc.owner ?? (quiet ? nil : defaultOwner), let file = ownerClassFile(owner) else {
            if !quiet { report("no owner class file yet: double-click a component to create it") }
            return nil
        }
        if let pw = projectWindow(containing: file), pw.hasUnsavedChanges(file) {
            report("\((file as NSString).lastPathComponent) has unsaved changes: outlets not synced", error: true)
            return nil
        }
        guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
        do {
            let name = (file as NSString).lastPathComponent
            let (t1, added) = try OwnerSource.ensureSlots(text, className: owner, slots: outletNames, file: name)
            let (t, protocols) = try OwnerSource.ensureProtocols(t1, className: owner, protocols: requiredProtocols, file: name)
            if t != text {
                try t.write(toFile: file, atomically: true, encoding: .utf8)
                projectWindow(containing: file)?.fileChangedByTool(file)
            }
            let what = added + protocols.map { "<protocol: \($0)>" }
            if !quiet || !protocols.isEmpty { report(what.isEmpty ? "outlets already declared" : "added " + what.joined(separator: ", ") + " to \(name)") }
            return added
        } catch {
            report("\(error)", error: true)
            return nil
        }
    }

    // MARK: test mode

    /// Builds a real window from the current uiDocument with the runtime loader. The owner class file (if in the
    /// project) is filed in first and a fresh owner instance is made; without an owner class the UI runs unconnected.
    @discardableResult
    public func enterTestMode() -> STUIInstance? {
        if let t = testUI { t.show(); return t }
        let I = STalk.shared.interpreter
        var owner: AnyObject? = nil
        if let name = uiDocument.doc.owner {
            if let file = ownerClassFile(name) {
                if let pw = projectWindow(containing: file) {
                    if let e = pw.project.reload(file, report: false) { report("owner class: " + e.report, error: true) }
                } else {
                    do { _ = try I.fileIn(file) } catch is STTerminated { return nil } catch let e as STError { report("owner class: " + e.report, error: true) } catch {}
                }
            }
            if let cls = NSClassFromString(name) {
                // Terminated in the debugger: the test is abandoned without a report.
                do { owner = try I.send(cls as AnyObject, "new", []) } catch is STTerminated { return nil } catch let e as STError { report("could not make a \(name): " + e.report, error: true) } catch {}
            } else {
                report("owner class \(name) is not loaded: testing without an owner")
            }
        }
        let ui: STUIInstance
        do { ui = try STUILoader.instantiate(uiDocument.doc.copy(), baseDirectory: baseDirectory, owner: owner, interpreter: I) } catch is STTerminated {
            return nil
        } catch {
            report("cannot test: \(error)", error: true)
            return nil
        }
        testUI = ui
        ui.window.title = ui.window.title + " — Test"
        if let w = window { ui.window.setFrameTopLeftPoint(NSPoint(x: w.frame.minX + 60, y: w.frame.maxY - 60)) }
        testCloseToken = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: ui.window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.testModeEnded() }
        }
        ui.show()
        if !ui.warnings.isEmpty { report("test: " + ui.warnings.joined(separator: " · ")) }
        updateTitleForTest()
        return ui
    }

    func testModeEnded() {
        if let t = testCloseToken { NotificationCenter.default.removeObserver(t) }
        testCloseToken = nil
        testUI = nil
        updateTitleForTest()
    }

    public func exitTestMode() { testUI?.close() }

    public func toggleTestMode() { if testUI != nil { exitTestMode() } else { enterTestMode() } }

    private func updateTitleForTest() { documentChangedTitleOnly() }
}
