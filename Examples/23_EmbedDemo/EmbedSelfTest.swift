import AppKit
import STalkCore
import STalkKit

/// `swift run EmbedDemo --selftest`: checks the embedding API from a host app.
@MainActor
enum EmbedSelfTest {
    static func scenarios(_ d: DemoDelegate) -> [STSelfTest.Scenario] {
        [.init("embed-demo") { t in run(t, d) }]
    }

    static func run(_ t: STSelfTest, _ d: DemoDelegate) {
        t.pump(0.3)
        let menu = NSApp.mainMenu?.item(withTitle: "s-talk")?.submenu
        t.check(menu != nil, "s-talk menu installed")
        t.check(menu?.items.map { $0.title } == ["Workspace", "Class Browser", "Transcript", "", "Inspect App"], "menu items",
                "\(menu?.items.map { $0.title } ?? [])")
        STalk.shared.installMenu()
        t.check(NSApp.mainMenu?.items.filter { $0.title == "s-talk" }.count == 1, "installMenu is idempotent")

        let m = try? STalk.shared.evaluate("model")
        t.check((m as AnyObject?) === d.model, "evaluate(\"model\") returns the host's model object")
        d.increment(nil); d.increment(nil)

        // Inspecting the pure Swift model shows its stored properties through Mirror.
        let ic = STalk.shared.inspect(d.model)
        t.pump(0.1)
        if let g = ic.root.child(named: "Swift properties (Mirror)") {
            let kids = ic.expand(g)
            t.check(kids.map { $0.name } == ["count", "title", "history", "created"], "Swift properties visible", "\(kids.map { $0.name })")
            t.check(kids.first { $0.name == "count" }?.valueText == "2", "count = 2 after two clicks")
            if let h = kids.first(where: { $0.name == "history" }) { t.check(ic.expand(h).map { $0.valueText } == ["1", "2"], "history elements") }
        } else { t.fail("no Mirror group: \(ic.root.children.map { $0.name })") }
        t.snapshot(ic.window, "embed-demo-inspector")

        // The host app is scriptable from Smalltalk.
        d.window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        t.wait(3) { NSApp.mainWindow != nil }
        if NSApp.mainWindow === d.window {
            let title = try? STalk.shared.evaluate("app mainWindow title")
            t.check(title as? String == "EmbedDemo", "app mainWindow title", "\(String(describing: title))")
        } else {
            t.log("  NOTE embed-demo: the demo window is not the main window here (app not frontmost); using app windows")
        }
        let viaWindows = try? STalk.shared.evaluate("((app windows) collect: [:w | w title]) includes: 'EmbedDemo'")
        t.check(viaWindows as AnyObject? === kCFBooleanTrue, "app windows include the demo window")
        // Smalltalk can drive the host UI: press the host's button through AppKit.
        let r = try? STalk.shared.evaluate("| b | b := (app windows detect: [:w | w title = 'EmbedDemo']) contentView subviews at: 1. b performClick: nil. b title")
        t.check(r as? String == "Increment" && d.model.count == 3, "Smalltalk clicks the host button (count \(d.model.count))", "\(String(describing: r))")

        // Workspace from the menu item, evaluating against the host's globals.
        if let item = menu?.items.first(where: { $0.title == "Workspace" }) { _ = item.target?.perform(item.action, with: item) }
        t.pump(0.1)
        if let ws = STalk.shared.toolWindowControllers.last as? WorkspaceWindowController {
            ws.editor.string = "model"
            ws.editor.setSelectedRange(NSRange(location: 5, length: 0))
            ws.editor.performPrintIt()
            t.check(ws.editor.string.hasPrefix("model ") && ws.editor.string.count > 6, "workspace from the menu evaluates host globals", ws.editor.string)
            t.snapshot(ws.window, "embed-demo-workspace")
        } else { t.fail("Workspace menu item did not open a workspace") }
        t.snapshot(d.window, "embed-demo-window")
    }
}
