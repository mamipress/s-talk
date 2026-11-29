import AppKit
import STalkCore
import STalkKit

/// Selftests for opening documents (Finder / Dock) and File ▸ Export as Application….
extension SelfTests {
    static var packaging: [STSelfTest.Scenario] {
        [
            .init("open-urls", openURLs),
            .init("export-app", exportApp),
        ]
    }

    static func openURLs(_ t: STSelfTest) {
        guard let delegate = NSApp.delegate as? AppDelegate else { t.fail("no app delegate"); return }
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("stalk-open-\(ProcessInfo.processInfo.processIdentifier)")
        try? fm.removeItem(at: dir)
        try? fm.createDirectory(at: dir.appendingPathComponent("Proj"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let note = dir.appendingPathComponent("note.st")
        try? "3 + 4".write(to: note, atomically: true, encoding: .utf8)
        try? "Smalltalk at: #OpenedByURL put: 42.".write(to: dir.appendingPathComponent("Proj/main.st"), atomically: true, encoding: .utf8)

        // A folder opens (and loads) as a project.
        let before = STalk.shared.projectWindows.count
        delegate.openURLs([dir.appendingPathComponent("Proj")])
        t.pump(0.3)
        t.check(STalk.shared.projectWindows.count == before + 1, "a folder opens a project window")
        t.check(((try? STalk.shared.evaluate("Smalltalk at: #OpenedByURL")) as? NSNumber)?.intValue == 42, "the project's main.st ran")

        // A source file opens in a workspace.
        delegate.openURLs([note])
        t.pump(0.3)
        let ws = STalk.shared.toolWindowControllers.compactMap { $0 as? WorkspaceWindowController }.last
        t.check(ws?.editor.string == "3 + 4", "a .st file opens in a workspace", ws?.editor.string ?? "no workspace")

        // A .stui goes to the registered opener (the UI builder).
        let saved = STalk.shared.documentOpeners["stui"]
        var opened: [String] = []
        STalk.shared.documentOpeners["stui"] = { opened.append($0) }
        let ui = dir.appendingPathComponent("Panel.stui")
        try? "{}".write(to: ui, atomically: true, encoding: .utf8)
        delegate.openURLs([ui, dir.appendingPathComponent("missing.st")])
        STalk.shared.documentOpeners["stui"] = saved
        t.check(opened == [ui.path], "a .stui file goes to the builder; missing files are ignored", "\(opened)")

        let item = NSApp.mainMenu?.item(withTitle: "File")?.submenu?.item(withTitle: "Export as Application…")
        t.check(item != nil, "File ▸ Export as Application… exists")
    }

    static func exportApp(_ t: STSelfTest) {
        guard AppExporter.locate() != nil else { t.skip("no STalkRunner / make-app.sh next to this build (run `swift build` first)"); return }
        let fm = FileManager.default
        let project = fm.currentDirectoryPath + "/Examples/12_Counter"
        guard fm.fileExists(atPath: project) else { t.skip("Examples/12_Counter not found (run from the repository root)"); return }
        let out = fm.temporaryDirectory.appendingPathComponent("stalk-export-\(ProcessInfo.processInfo.processIdentifier)").path
        defer { try? fm.removeItem(atPath: out) }
        t.check(AppExporter.defaultName(for: project) == "Counter", "default name drops the chapter prefix")
        do {
            let app = try AppExporter.export(project: project, name: "Counter", outputDirectory: out)
            t.check(fm.fileExists(atPath: app + "/Contents/Resources/Project/main.st"), "the project is inside the bundle")
            let info = NSDictionary(contentsOfFile: app + "/Contents/Info.plist")
            t.check(info?["CFBundleExecutable"] as? String == "Counter" && info?["CFBundleIdentifier"] as? String == "com.example.Counter",
                    "Info.plist names the executable and a bundle identifier")
            let (verify, _) = run("/usr/bin/codesign", ["--verify", "--deep", "--strict", app])
            t.check(verify == 0, "codesign --verify accepts the exported application")
            let (status, output) = run(app + "/Contents/MacOS/Counter", ["--selfcheck"])
            t.check(status == 0 && output.contains("window=\"Counter\"") && output.contains("bundled=true"),
                    "the exported application starts and opens its window", output)
        } catch {
            t.fail("export failed: \(error)")
        }
    }

    static func run(_ tool: String, _ args: [String]) -> (Int32, String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return (-1, "cannot run \(tool)") }
        let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        return (p.terminationStatus, out)
    }
}
