import AppKit
import STalkKit

/// The menu bar of a packaged application: app menu, File, Edit, Window. The project's `main.st` may add menus.
@MainActor
enum RunnerMenus {
    static func item(_ title: String, _ action: Selector, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        return i
    }

    static func build(appName: String, developer: Bool) -> NSMenu {
        let main = NSMenu(title: "Main Menu")
        func top(_ title: String, _ menu: NSMenu) {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            i.submenu = menu
            main.addItem(i)
        }

        let app = NSMenu(title: appName)
        app.addItem(item("About \(appName)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        let si = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        si.submenu = services
        app.addItem(si)
        NSApplication.shared.servicesMenu = services
        app.addItem(.separator())
        app.addItem(item("Hide \(appName)", #selector(NSApplication.hide(_:)), "h"))
        app.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        app.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        app.addItem(.separator())
        app.addItem(item("Quit \(appName)", #selector(NSApplication.terminate(_:)), "q"))
        // The item's own title stays empty (AppKit shows the process name): a project may add a menu titled
        // like the app, and looks it up with `mainMenu itemWithTitle:`.
        top("", app)

        // Save / Save As… go down the responder chain (first responder, window, window delegate, app delegate);
        // they are disabled when nobody implements them.
        let file = NSMenu(title: "File")
        file.addItem(item("Close", #selector(NSWindow.performClose(_:)), "w"))
        file.addItem(.separator())
        file.addItem(item("Save", NSSelectorFromString("saveDocument:"), "s"))
        file.addItem(item("Save As…", NSSelectorFromString("saveDocumentAs:"), "s", [.command, .shift]))
        top("File", file)

        let edit = NSMenu(title: "Edit")
        edit.addItem(item("Undo", Selector(("undo:")), "z"))
        edit.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        edit.addItem(.separator())
        edit.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        edit.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        edit.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        edit.addItem(item("Delete", #selector(NSText.delete(_:))))
        edit.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        edit.addItem(.separator())
        let find = NSMenu(title: "Find")
        for (title, key, mods, action) in [
            ("Find…", "f", NSEvent.ModifierFlags.command, NSFindPanelAction.showFindPanel),
            ("Find Next", "g", .command, .next),
            ("Find Previous", "g", [.command, .shift], .previous),
            ("Use Selection for Find", "e", .command, .setFindString),
        ] {
            let f = item(title, #selector(NSTextView.performFindPanelAction(_:)), key, mods)
            f.tag = Int(action.rawValue)
            find.addItem(f)
        }
        let fi = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        fi.submenu = find
        edit.addItem(fi)
        top("Edit", edit)

        if developer {
            top("Develop", STalkMenus.toolsMenu(title: "Develop", includeInspectApp: true))
            top("Debug", STalkMenus.debugMenu())
        }

        let window = NSMenu(title: "Window")
        window.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        window.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        window.addItem(.separator())
        window.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        top("Window", window)
        NSApplication.shared.windowsMenu = window
        return main
    }
}
