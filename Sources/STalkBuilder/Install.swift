import AppKit
import STalkCore
import STalkKit
import STalkUI

/// Hooks the builder into the IDE: `.stui` files in project windows, File ▸ New UI…, `sys editUI:` and `sys loadUI:`.
@MainActor
public enum STalkBuilder {
    public static func install() {
        let I = STalk.shared.interpreter
        STUIRuntime.install(I)
        STalk.shared.documentOpeners["stui"] = { path in
            MainActor.assumeIsolated {
                do { try BuilderWindowController.open(path: path) } catch {
                    let a = NSAlert()
                    a.messageText = "Cannot open \((path as NSString).lastPathComponent)"
                    a.informativeText = "\(error)"
                    a.runModal()
                }
            }
        }
        BuilderMenus.install()
        STalk.shared.newUIHandler = { MainActor.assumeIsolated { newUIWithPanel() } }
        I.hostPrimitives["editUI:"] = { I, a in
            guard let path = a[0] as? String else { throw STUIRuntime.runtimeError("sys editUI: expects a path string") }
            let full = I.absolutePathForTools(path)
            nonisolated(unsafe) var failure: Error?
            MainActor.assumeIsolated {
                do { try BuilderWindowController.open(path: full) } catch { failure = error }
            }
            if let e = failure { throw STUIRuntime.runtimeError("\(e)") }
            return nil
        }
    }

    /// File ▸ New UI…: asks where to save, creates a `.stui` with an empty window and opens the builder.
    static func newUIWithPanel() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Untitled.stui"
        panel.message = "Create a UI (.stui) — put it in a project directory to connect it to an owner class"
        if let p = STalk.shared.projectWindows.first { panel.directoryURL = URL(fileURLWithPath: p.project.root) }
        guard panel.runModal() == .OK, var url = panel.url else { return }
        if url.pathExtension != "stui" { url.appendPathExtension("stui") }
        do {
            try BuilderWindowController.newDocument(at: url.path)
            for pw in STalk.shared.projectWindows where url.path.hasPrefix(pw.project.root + "/") { pw.refreshOutline() }
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
