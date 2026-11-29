import AppKit
import STalkKit

/// File ▸ Export as Application…: turns the front project into a standalone .app by running
/// Packaging/make-app.sh with the STalkRunner that ships inside the IDE bundle (or, in a source
/// checkout, the one built next to this executable).
@MainActor
final class AppExporter: NSObject, NSMenuItemValidation {
    static let shared = AppExporter()

    struct Tools { let script: String; let runner: String }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    static func locate() -> Tools? {
        let fm = FileManager.default
        let bundle = Bundle.main
        if let res = bundle.resourcePath {
            let t = Tools(script: res + "/Packaging/make-app.sh", runner: bundle.bundlePath + "/Contents/Helpers/STalkRunner")
            if fm.isExecutableFile(atPath: t.script), fm.isExecutableFile(atPath: t.runner) { return t }
        }
        // Source checkout: .build/<config>/STalkRunner next to this executable, Packaging/ in an ancestor directory.
        guard let exe = bundle.executableURL?.resolvingSymlinksInPath() else { return nil }
        let runner = exe.deletingLastPathComponent().appendingPathComponent("STalkRunner").path
        guard fm.isExecutableFile(atPath: runner) else { return nil }
        var dir = exe.deletingLastPathComponent()
        for _ in 0..<6 {
            let script = dir.appendingPathComponent("Packaging/make-app.sh").path
            if fm.isExecutableFile(atPath: script) { return Tools(script: script, runner: runner) }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }

    /// Runs make-app.sh; answers the path of the application. Throws `Failure` with the script's output.
    @discardableResult
    static func export(project: String, name: String, outputDirectory: String) throws -> String {
        guard let tools = locate() else { throw Failure(description: "The packaging tools (make-app.sh and STalkRunner) were not found.") }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [tools.script, project, "--name", name, "--output", outputDirectory, "--runner", tools.runner]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { throw Failure(description: "\(error)") }
        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        let app = (outputDirectory as NSString).appendingPathComponent(name + ".app")
        guard p.terminationStatus == 0, FileManager.default.fileExists(atPath: app) else { throw Failure(description: output) }
        return app
    }

    /// Adds the menu item below File ▸ Open Project….
    static func installMenuItem() {
        guard let file = NSApp.mainMenu?.item(withTitle: "File")?.submenu, file.item(withTitle: "Export as Application…") == nil else { return }
        let item = NSMenuItem(title: "Export as Application…", action: #selector(exportFrontProject(_:)), keyEquivalent: "")
        item.target = shared
        let at = file.indexOfItem(withTitle: "Open Project…")
        file.insertItem(item, at: at >= 0 ? at + 1 : file.numberOfItems)
    }

    /// The project of the front window, else the only open project.
    static func frontProject() -> ProjectWindowController? {
        let all = STalk.shared.projectWindows
        if let key = all.first(where: { $0.window?.isKeyWindow == true || $0.window?.isMainWindow == true }) { return key }
        return all.count == 1 ? all[0] : nil
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        AppExporter.locate() != nil && AppExporter.frontProject() != nil
    }

    @objc func exportFrontProject(_ sender: Any?) {
        guard let project = AppExporter.frontProject()?.project.root else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = "Export as Application"
        panel.prompt = "Export"
        panel.nameFieldStringValue = AppExporter.defaultName(for: project) + ".app"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let alert = NSAlert()
        do {
            let app = try AppExporter.export(project: project, name: name, outputDirectory: url.deletingLastPathComponent().path)
            alert.messageText = "Exported \(name).app"
            alert.informativeText = "The application is signed ad-hoc (it runs on this Mac) and has a placeholder bundle identifier. "
                + "To distribute it, use Packaging/make-app.sh with --bundle-id and --sign."
            alert.addButton(withTitle: "Show in Finder")
            alert.addButton(withTitle: "OK")
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: app)]) }
        } catch {
            alert.alertStyle = .warning
            alert.messageText = "The application could not be exported."
            alert.informativeText = String("\(error)".suffix(1200))
            alert.runModal()
        }
    }

    /// "20_Memo" → "Memo".
    static func defaultName(for project: String) -> String {
        let base = (project as NSString).lastPathComponent
        let trimmed = base.replacingOccurrences(of: "^[0-9]+_", with: "", options: .regularExpression)
        return trimmed.isEmpty ? base : trimmed
    }
}
