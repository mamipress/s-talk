import Foundation
import STalkCore
import STalkPackages

let packageUsage = """
usage: stalk pkg add <git URL | zip URL or file | folder> [--version RANGE | --rev REV] [--name NAME]
       stalk pkg install             make Packages/ match stalk.json and stalk.lock
       stalk pkg update [NAME...]    move packages (all, or the named ones) to the newest versions their ranges allow
       stalk pkg remove NAME         remove a dependency of the application
       stalk pkg list                installed packages and their state
       stalk pkg check               check without fetching: stalk.lock against Packages/, name collisions
options: --project DIR   the project (default: the current directory)
         --dry-run       show the plan, change nothing (add, install, update, remove)
         --force         replace locally modified or unmanaged folders in Packages/
Version ranges: ^1.2.0 (1.x from 1.2.0), ~1.2.0 (1.2.x), >=1.0, 1.2.3 (exactly).
The download cache is ~/Library/Caches/s-talk/packages (or $STALK_PACKAGE_CACHE).

"""

/// `stalk pkg …`; answers the exit code.
func runPackageCommand(_ arguments: [String], interpreter: STInterpreter) -> Int32 {
    var args = arguments
    var project = FileManager.default.currentDirectoryPath
    var dryRun = false, force = false
    var options: [String: String] = [:]
    var i = 0
    while i < args.count {
        let a = args[i]
        func take() -> String? {
            guard i + 1 < args.count else { return nil }
            let v = args[i + 1]
            args.removeSubrange(i...(i + 1))
            return v
        }
        switch a {
        case "--project", "--version", "--rev", "--name":
            guard let v = take() else { writeErr("stalk pkg: \(a) needs a value\n"); return 2 }
            if a == "--project" { project = v } else { options[a] = v }
        case "--dry-run": dryRun = true; args.remove(at: i)
        case "--force": force = true; args.remove(at: i)
        case "-h", "--help": writeOut(packageUsage); return 0
        default:
            if a.hasPrefix("--") { writeErr("stalk pkg: unknown option \(a)\n" + packageUsage); return 2 }
            i += 1
        }
    }
    guard let command = args.first else { writeErr(packageUsage); return 2 }
    let rest = Array(args.dropFirst())
    let root = CLIPaths.absolute(project)
    guard CLIPaths.isDirectory(root) else { writeErr("stalk pkg: not a folder: \(project)\n"); return 2 }
    let manager = STPackageManager(root: root)
    manager.force = force
    manager.progress = { writeOut("  \($0)\n") }
    do {
        switch command {
        case "list": return try listPackages(root)
        case "check": return checkPackages(root, interpreter: interpreter)
        case "install":
            guard rest.isEmpty else { break }
            return try change(manager, interpreter, dryRun) { try manager.prepareInstall() }
        case "update":
            return try change(manager, interpreter, dryRun) { try manager.prepareUpdate(rest) }
        case "remove":
            guard rest.count == 1 else { break }
            return try change(manager, interpreter, dryRun) { try manager.prepareRemove(rest[0]) }
        case "add":
            guard rest.count == 1 else { break }
            let r = STAddRequest(location: addLocation(rest[0]), version: options["--version"], rev: options["--rev"], name: options["--name"])
            return try change(manager, interpreter, dryRun) { try manager.prepareAdd(r) }
        default:
            writeErr("stalk pkg: unknown command \(command)\n" + packageUsage)
            return 2
        }
    } catch {
        writeErr("stalk pkg: \(error)\n")
        return 1
    }
    writeErr(packageUsage)
    return 2
}

/// A local folder or file given on the command line is relative to the current directory.
private func addLocation(_ s: String) -> String {
    if s.contains("://") || s.hasPrefix("git@") { return s }
    return CLIPaths.absolute(s)
}

private func change(_ manager: STPackageManager, _ interpreter: STInterpreter, _ dryRun: Bool,
                    _ prepare: () throws -> STPreparedChange) throws -> Int32 {
    let prepared = try prepare()
    let plan: STPackagePlan
    do { plan = try manager.plan(prepared, interpreter: interpreter) } catch {
        manager.discard(prepared)
        throw error
    }
    printPlan(plan)
    if !plan.canApply {
        if !plan.collisions.isEmpty {
            writeOut("Name collisions (nothing was changed):\n")
            for c in plan.collisions {
                for line in (c.messageText ?? "").split(separator: "\n") { writeOut("  \(line)\n") }
            }
        }
        if !plan.cocoaReplacements.isEmpty {
            writeOut("Packages may not replace methods of Objective-C classes (nothing was changed):\n")
            for r in plan.cocoaReplacements { writeOut("  \(replacementLine(r, root: manager.root))\n") }
        }
        manager.discard(prepared)
        return 1
    }
    if dryRun {
        manager.discard(prepared)
        writeOut("Dry run: nothing was changed.\n")
        return 0
    }
    try manager.apply(plan)
    writeOut(plan.changes.isEmpty ? "Packages/ is up to date.\n" : "Updated \(prepared.manifestChanged ? "stalk.json, " : "")stalk.lock and Packages/.\n")
    return 0
}

/// `-[NSString length] in Packages/Rude/Rude.st:2 (package Rude)`.
private func replacementLine(_ r: STCocoaReplacement, root: String) -> String {
    let file = r.file.hasPrefix(root + "/") ? String(r.file.dropFirst(root.count + 1)) : r.file
    return "\(r.methodName) in \(file):\(r.line) (package \(r.package))"
}

private func printPlan(_ plan: STPackagePlan) {
    if !plan.changes.isEmpty {
        writeOut("Changes:\n")
        for c in plan.changes { writeOut("  \(c.summary)\n") }
    }
    if !plan.newClasses.isEmpty {
        writeOut("Classes: " + plan.newClasses.map { "\($0.className) (\($0.package))" }.joined(separator: ", ") + "\n")
    }
    if !plan.extensionsOfExistingClasses.isEmpty {
        writeOut("Extensions of existing classes:\n")
        for e in plan.extensionsOfExistingClasses { writeOut("  \(e.className) (\(e.package)): \(e.selectors.joined(separator: " "))\n") }
    }
    for n in plan.prepared.notes { writeOut("Note: \(n)\n") }
}

private func listPackages(_ root: String) throws -> Int32 {
    let statuses = try STPackageCheck.statuses(root: root)
    let manifest = try STManifest.read(directory: root, display: STManifest.fileName)
    var rows: [[String]] = []
    for s in statuses {
        let state: String
        switch s.state {
        case .ok: state = "ok"
        case .modified: state = "modified locally"
        case .missing: state = "missing (run `stalk pkg install`)"
        case .notInLock: state = "not in stalk.lock"
        case .unused: state = "not required"
        }
        let version = s.entry.map { $0.version.map { "\($0)" } ?? "-" } ?? s.folder?.manifest?.version.map { "\($0)" } ?? "-"
        let direct = manifest?.dependencies[s.name] != nil ? "" : " (dependency)"
        rows.append([s.name, version, (s.entry?.sourceDescription ?? "Packages/\(s.name)") + direct, state])
    }
    for (name, src) in (manifest?.dependencies ?? [:]).sorted(by: { $0.key < $1.key }) where !statuses.contains(where: { $0.name == name }) {
        rows.append([name, "-", src.description, "not installed (run `stalk pkg install`)"])
    }
    if rows.isEmpty { writeOut("No packages.\n"); return 0 }
    let widths = (0..<3).map { c in rows.map { $0[c].count }.max()! }
    for r in rows {
        writeOut((0..<3).map { r[$0].padding(toLength: widths[$0], withPad: " ", startingAt: 0) }.joined(separator: "  ") + "  " + r[3] + "\n")
    }
    return 0
}

private func checkPackages(_ root: String, interpreter: STInterpreter) -> Int32 {
    var problems = STPackageCheck.problems(root: root)
    do {
        for c in try interpreter.nameCollisions(inDirectory: root) {
            problems += (c.messageText ?? "").split(separator: "\n").map(String.init)
        }
        let resolved = (root as NSString).resolvingSymlinksInPath
        for r in try interpreter.cocoaReplacements(inDirectory: root) {
            problems.append("\(replacementLine(r, root: resolved)) would replace an existing Objective-C method; packages may not do that")
        }
    } catch let e as STError {
        problems.append(e.fullDescription)
    } catch {
        problems.append("\(error)")
    }
    if problems.isEmpty {
        let n = STProjectLayout.packageFolders(root: root).0.count
        writeOut("ok: \(n) package\(n == 1 ? "" : "s"), stalk.lock matches Packages/, no name collisions\n")
        return 0
    }
    for p in problems { writeOut("problem: \(p)\n") }
    return 1
}

enum CLIPaths {
    static func absolute(_ p: String) -> String {
        let e = (p as NSString).expandingTildeInPath
        return ((e.hasPrefix("/") ? e : (FileManager.default.currentDirectoryPath as NSString).appendingPathComponent(e)) as NSString).standardizingPath
    }
    static func isDirectory(_ p: String) -> Bool {
        var d: ObjCBool = false
        return FileManager.default.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }
}
