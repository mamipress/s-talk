import AppKit

/// Menu construction shared by the IDE (full main menu) and host apps (`STalk.shared.installMenu()`).
@MainActor
public enum STalkMenus {
    /// Target for tool menu items (they must work in host apps without a responder chain for them).
    final class Actions: NSObject, NSMenuItemValidation {
        static let shared = Actions()
        @objc func newWorkspace(_ s: Any?) { MainActor.assumeIsolated { STalk.shared.showWorkspace() } }
        @objc func classBrowser(_ s: Any?) { MainActor.assumeIsolated { _ = STalk.shared.browse(nil) } }
        @objc func transcript(_ s: Any?) { MainActor.assumeIsolated { STalk.shared.showTranscript() } }
        @objc func inspectApp(_ s: Any?) { MainActor.assumeIsolated { _ = STalk.shared.inspect(NSApplication.shared) } }
        @objc func interrupt(_ s: Any?) { MainActor.assumeIsolated { STalk.shared.interrupt() } }
        @objc func toggleDebugOnError(_ s: Any?) {
            MainActor.assumeIsolated { STalk.shared.setDebugOnError(!STalk.shared.debugOnError, persist: true) }
        }
        func validateMenuItem(_ item: NSMenuItem) -> Bool {
            MainActor.assumeIsolated {
                if item.action == #selector(toggleDebugOnError(_:)) {
                    item.state = STalk.shared.debugOnError ? .on : .off
                    return STalk.shared.debuggerAllowed
                }
                return true
            }
        }
        @objc func newUI(_ s: Any?) { MainActor.assumeIsolated { if let h = STalk.shared.newUIHandler { h() } else { NSSound.beep() } } }
        @objc func openProject(_ s: Any?) {
            MainActor.assumeIsolated {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.canChooseFiles = false
                panel.prompt = "Open Project"
                panel.message = "Choose a directory of .st files"
                guard panel.runModal() == .OK, let url = panel.url else { return }
                STalk.shared.openProject(url.path)
            }
        }
    }

    static func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.target = target
        return i
    }

    /// Top-level menus contributed by other modules (the UI builder), inserted before Window by `buildMainMenu`.
    /// A menu whose title already exists is appended to that menu.
    public static var extraMenus: [() -> NSMenu] = []

    /// Workspace / Class Browser / Transcript (/ Inspect App).
    public static func toolsMenu(title: String, includeInspectApp: Bool) -> NSMenu {
        let m = NSMenu(title: title)
        let a = Actions.shared
        m.addItem(item("Workspace", #selector(Actions.newWorkspace(_:)), target: a))
        m.addItem(item("Class Browser", #selector(Actions.classBrowser(_:)), "b", [.command, .shift], target: a))
        m.addItem(item("Transcript", #selector(Actions.transcript(_:)), "t", [.command, .shift], target: a))
        if includeInspectApp {
            m.addItem(.separator())
            m.addItem(item("Inspect App", #selector(Actions.inspectApp(_:)), target: a))
        }
        return m
    }

    /// Commands of the frontmost debugger window (disabled when no debugger window is key).
    public static func debugMenu() -> NSMenu {
        let m = NSMenu(title: "Debug")
        typealias D = DebuggerWindowController
        m.addItem(item("Proceed", #selector(D.proceedCommand(_:)), "\r"))
        m.addItem(item("Restart", #selector(D.restartCommand(_:)), "r", [.command, .shift]))
        m.addItem(item("Restart and Step", #selector(D.restartAndStepCommand(_:)), "r", [.command, .shift, .option]))
        m.addItem(item("Return…", #selector(D.returnCommand(_:))))
        m.addItem(item("Terminate", #selector(D.terminateCommand(_:))))
        m.addItem(.separator())
        m.addItem(item("Step Into", #selector(D.stepIntoCommand(_:)), "i", [.command, .shift]))
        m.addItem(item("Step Over", #selector(D.stepOverCommand(_:)), "j", [.command, .shift]))
        m.addItem(item("Step Out", #selector(D.stepOutCommand(_:)), "u", [.command, .shift]))
        m.addItem(.separator())
        m.addItem(item("Open in Editor", #selector(D.openInEditor(_:))))
        return m
    }

    /// The complete main menu of the standalone IDE.
    public static func buildMainMenu(appName: String, openAction: Selector, newAction: Selector) -> NSMenu {
        let main = NSMenu(title: "Main Menu")
        func top(_ title: String, _ menu: NSMenu) { let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""); i.submenu = menu; main.addItem(i) }

        let app = NSMenu(title: appName)
        app.addItem(item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        let si = NSMenuItem(title: "Services", action: nil, keyEquivalent: ""); si.submenu = services
        app.addItem(si)
        NSApplication.shared.servicesMenu = services
        app.addItem(.separator())
        app.addItem(item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"))
        top(appName, app)

        let file = NSMenu(title: "File")
        file.addItem(item("New Workspace", newAction, "n"))
        file.addItem(item("New UI…", #selector(Actions.newUI(_:)), "n", [.command, .shift], target: Actions.shared))
        file.addItem(item("Open…", openAction, "o"))
        file.addItem(item("Open Project…", #selector(Actions.openProject(_:)), "o", [.command, .shift], target: Actions.shared))
        file.addItem(.separator())
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(item("Save", #selector(WorkspaceWindowController.saveDocument(_:)), "s"))
        file.addItem(item("Save As…", #selector(WorkspaceWindowController.saveDocumentAs(_:)), "s", [.command, .shift]))
        top("File", file)

        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        let find = NSMenu(title: "Find")
        let f1 = item("Find…", #selector(NSTextView.performFindPanelAction(_:)), "f"); f1.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
        let f2 = item("Find Next", #selector(NSTextView.performFindPanelAction(_:)), "g"); f2.tag = Int(NSFindPanelAction.next.rawValue)
        let f3 = item("Find Previous", #selector(NSTextView.performFindPanelAction(_:)), "g", [.command, .shift]); f3.tag = Int(NSFindPanelAction.previous.rawValue)
        let f4 = item("Use Selection for Find", #selector(NSTextView.performFindPanelAction(_:)), "e"); f4.tag = Int(NSFindPanelAction.setFindString.rawValue)
        for f in [f1, f2, f3, f4] { find.addItem(f) }
        let fi = NSMenuItem(title: "Find", action: nil, keyEquivalent: ""); fi.submenu = find
        edit.addItem(fi)
        top("Edit", edit)

        let st = NSMenu(title: "Smalltalk")
        st.addItem(item("Do it", #selector(CodeTextView.doIt(_:)), "d"))
        st.addItem(item("Print it", #selector(CodeTextView.printIt(_:)), "p"))
        st.addItem(item("Inspect it", #selector(CodeTextView.inspectIt(_:)), "i"))
        st.addItem(.separator())
        st.addItem(item("Interrupt", #selector(Actions.interrupt(_:)), ".", target: Actions.shared))
        st.addItem(item("Debug on Error", #selector(Actions.toggleDebugOnError(_:)), target: Actions.shared))
        st.addItem(.separator())
        st.addItem(item("Complete", #selector(CodeTextView.completeCode(_:)), " ", [.control]))
        st.addItem(item("Quick Help", #selector(CodeTextView.showQuickHelp(_:)), "?", [.control, .command]))
        top("Smalltalk", st)

        top("Debug", debugMenu())

        let tools = toolsMenu(title: "Tools", includeInspectApp: true)
        top("Tools", tools)

        for make in extraMenus {
            let m = make()
            guard let existing = main.items.first(where: { $0.submenu?.title == m.title })?.submenu else { top(m.title, m); continue }
            existing.addItem(.separator())
            for i in m.items { m.removeItem(i); existing.addItem(i) }
        }

        let window = NSMenu(title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        top("Window", window)
        NSApplication.shared.windowsMenu = window

        let help = NSMenu(title: "Help")
        top("Help", help)
        NSApplication.shared.helpMenu = help
        return main
    }
}
