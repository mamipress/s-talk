import AppKit
import STalkKit

// EmbedDemo: a minimal AppKit app that embeds s-talk.
// The only s-talk-specific lines are in applicationDidFinishLaunching (installMenu + setGlobal).

/// A pure Swift model (no @objc, not an NSObject): visible read-only in the s-talk inspector via Mirror.
final class CounterModel {
    var count = 0
    var title = "Clicks"
    var history: [Int] = []
    private var created = Date(timeIntervalSince1970: 0)
    func increment() { count += 1; history.append(count) }
}

@MainActor
final class DemoDelegate: NSObject, NSApplicationDelegate {
    let model = CounterModel()
    var window: NSWindow!
    let label = NSTextField(labelWithString: "Clicks: 0")

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenu()
        buildWindow()

        // --- embedding s-talk ---
        STalk.shared.installMenu()
        STalk.shared.setGlobal("app", value: NSApp)
        STalk.shared.setGlobal("model", value: model)
        // ------------------------

        if let which = STSelfTest.requested() {
            STSelfTest(EmbedSelfTest.scenarios(self)).start(which)
        }
    }

    func buildWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 160), styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "EmbedDemo"
        window.isReleasedWhenClosed = false
        let button = NSButton(title: "Increment", target: self, action: #selector(increment(_:)))
        label.font = .systemFont(ofSize: 20, weight: .medium)
        let hint = NSTextField(labelWithString: "Try the s-talk menu: Workspace, Inspect App, Class Browser.")
        hint.textColor = .secondaryLabelColor
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        let stack = NSStackView(views: [label, button, hint])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit EmbedDemo", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    @objc func increment(_ sender: Any?) {
        model.increment()
        label.stringValue = "\(model.title): \(model.count)"
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = DemoDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.regular)
    app.activate(ignoringOtherApps: true)
    withExtendedLifetime(delegate) { app.run() }
}
