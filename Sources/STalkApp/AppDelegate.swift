import AppKit
import STalkBuilder
import STalkKit
import STalkPackagesUI
import STalkSwiftUIX
import STalkUI
import UniformTypeIdentifiers

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let sample = """
    "s-talk workspace. Put the cursor on a line (or select code) and use
     ⌘D Do it, ⌘P Print it, ⌘I Inspect it. Variables need no declaration."

    3 + 4 * 2.
    (1 to: 10) collect: [:i | i * i].
    NSDate date.
    NSProcessInfo processInfo operatingSystemVersionString.

    "AppKit is available directly:"
    w := NSWindow alloc initWithContentRect: (200@300 extent: 320@120) styleMask: 15 backing: 2 defer: false.
    w setTitle: 'Hello from s-talk'.
    b := NSButton buttonWithTitle: 'Click me' target: nil action: nil.
    b setFrame: (100@40 extent: 120@32). w contentView addSubview: b.
    b onAction: [:sender | Transcript showCr: 'clicked ', sender title].
    w makeKeyAndOrderFront: nil.

    w inspect.
    sys browse: NSWindow.
    """

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Stage 4: SwiftUIX components in the registry, the UI builder and `sys loadUI:` / `sys editUI:`.
        STalkSwiftUIX.register()
        STalkBuilder.install()
        NSApp.mainMenu = STalkMenus.buildMainMenu(appName: "s-talk", openAction: #selector(openDocument(_:)), newAction: #selector(newWorkspace(_:)))
        AppExporter.installMenuItem()
        STalkPackagesUI.install()
        // The debugger: on, except for --selftest runs and STALK_DEBUGGER=0 (`sys debugOnError: true` still enables it).
        if STalk.debuggerEnabledAtLaunch() { STalk.shared.enableDebugger() }
        launched = true
        // `STalkApp <directory>` opens that directory as a project (may be combined with --selftest).
        if let dir = AppDelegate.projectArgument() { SelfTests.launchProject = STalk.shared.openProject(dir) }
        if let which = STSelfTest.requested() {
            let st = STSelfTest(SelfTests.all)
            st.afterEach = { STUIInstance.closeAll() }
            st.start(which, timeout: 420)
            return
        }
        if SelfTests.launchProject != nil { NSApp.activate(ignoringOtherApps: true); return }
        // Launched by opening a document or folder (Finder, Dock, "Open With"): no sample workspace.
        if !pendingURLs.isEmpty {
            openURLs(pendingURLs)
            pendingURLs = []
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        STalk.shared.showWorkspace(text: AppDelegate.sample)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The first argument naming an existing directory (not the value of --selftest).
    static func projectArgument(_ args: [String] = CommandLine.arguments) -> String? {
        var skip = false
        for a in args.dropFirst() {
            if skip { skip = false; continue }
            if a == "--selftest" { skip = true; continue }
            if a.hasPrefix("-") { continue }
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: a, isDirectory: &isDir), isDir.boolValue { return a }
        }
        return nil
    }

    private var launched = false
    private var pendingURLs: [URL] = []

    /// Finder double-click, "Open With", drop on the Dock icon. Requests arriving before the tools are
    /// installed wait for applicationDidFinishLaunching.
    func application(_ application: NSApplication, open urls: [URL]) {
        // AppKit also reports bare command-line arguments here; those are handled by projectArgument / --selftest.
        let args = Set(CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL.path })
        let wanted = urls.filter { !args.contains($0.standardizedFileURL.path) }
        if launched { openURLs(wanted) } else { pendingURLs += wanted }
    }

    /// Folders open as projects, `.stui` in the UI builder, other files in a workspace.
    func openURLs(_ urls: [URL]) {
        for url in urls {
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue { STalk.shared.openProject(url.path); continue }
            if url.pathExtension == "stui" { STalk.shared.documentOpeners["stui"]?(url.path); continue }
            STalk.shared.showWorkspace(text: nil).load(from: url)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Paused evaluations are terminated first; the app quits once they have unwound.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        STalk.shared.debuggerAllowsTermination() ? .terminateNow : .terminateCancel
    }

    @objc func newWorkspace(_ sender: Any?) { STalk.shared.showWorkspace() }

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "st") ?? .plainText, UTType(filenameExtension: "stui") ?? .json, .plainText]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if url.pathExtension == "stui" { STalk.shared.documentOpeners["stui"]?(url.path); continue }
            STalk.shared.showWorkspace(text: nil).load(from: url)
        }
    }
}
