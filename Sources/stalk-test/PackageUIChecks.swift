import Foundation
import STalkCore
import STalkPackages

// Stage 7, step 3: the core parts the IDE's Packages window uses (the window itself is tested by --selftest packages).

func runPackageUIChecks() {
    runnerCheck("stage7 packages: availableUpdates lists newer versions in range only; loadPackages loads an added package (definitions only, collisions checked)") {
        var problems: [String] = []
        let f = FakeFetcher()
        f.add("https://e.invalid/a", "PkUpA", "1.0.0")
        f.add("https://e.invalid/b", "PkUpB", "1.0.0")
        let p = tempDir("pkg-ui-updates")
        write(p, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p, fetcher: f)
        if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: "https://e.invalid/a")) }).error { problems.append("add a: \(e)") }
        if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: "https://e.invalid/b", version: "~1.0.0")) }).error { problems.append("add b: \(e)") }
        f.add("https://e.invalid/a", "PkUpA", "1.3.0")
        f.add("https://e.invalid/a", "PkUpA", "2.0.0")   // outside ^1.0.0
        f.add("https://e.invalid/b", "PkUpB", "1.1.0")   // outside ~1.0.0
        let updates = try testManager(p, fetcher: f).availableUpdates()
        if updates != ["PkUpA": STSemVer(1, 3, 0)] { problems.append("updates \(updates)") }
        let lockedA = try STLockfile.read(directory: p)?.packages["PkUpA"]?.version
        if !FileManager.default.fileExists(atPath: p + "/Packages/PkUpA") || lockedA != STSemVer(1, 0, 0) {
            problems.append("availableUpdates changed something")
        }
        // loadPackages: a project loaded before the package was added gets it without reloading the project.
        let q = tempDir("pkg-ui-load")
        write(q, "App.st", "NSObject subclass: PkUiApp [ ]\n")
        let J = pkgQuietInterpreter()
        let project = STProject(root: q, interpreter: J)
        if !project.load().isEmpty { problems.append("load") }
        write(q, "Packages/PkUiNew/stalk.json", packageManifest("PkUiNew", "0.1.0"))
        write(q, "Packages/PkUiNew/New.st", "NSObject subclass: PkUiNew [ v [ ^ 7 ] ]\nTranscript showCr: 'ran'.\n")
        write(q, "Packages/PkUiBad/Bad.st", "NSObject subclass: PkUiApp [ ]\n")
        var reloaded: [String] = []
        project.onReload = { path, _ in reloaded.append((path as NSString).lastPathComponent) }
        var transcript = ""
        J.transcriptOutput = { transcript += $0 }
        let errors = project.loadPackages(["PkUiNew", "PkUiBad"])
        if (try? J.evaluate("PkUiNew new v")) as? NSNumber != 7 { problems.append("PkUiNew not loaded") }
        if transcript.contains("ran") { problems.append("a top-level statement of a package ran") }
        if errors.count != 1 || !(errors.first is STNameCollision) { problems.append("errors \(errors.map { $0.fullDescription })") }
        if reloaded != ["New.st"] { problems.append("onReload \(reloaded)") }
        // Summaries list the methods of class bodies (to tell what an update drops).
        let preview = try J.packagePreview(root: q, packagesDirectory: q + "/Packages")
        if preview.summaries["PkUiNew"]?.classMethods != ["PkUiNew": ["v"]] { problems.append("classMethods \(String(describing: preview.summaries["PkUiNew"]))") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }
}
