import Foundation
import STShim

/// A package of a project: the folder `<root>/Packages/<name>/` (STAGE7-PACKAGES-DESIGN 8.5).
public struct STPackageFolder {
    public let name: String
    public let path: String
    /// Its `stalk.json`; nil when it has none (no dependencies).
    public let manifest: STManifest?
    public var dependencies: [String] { manifest?.dependencies.keys.sorted() ?? [] }
}

/// Which files of a project folder are loaded, and as what.
public enum STProjectLayout {
    public static let packagesFolder = "Packages"

    /// `.st` files below `dir`, sorted by relative path. Skipped: dot files and folders, subfolders that have their
    /// own `stalk.json` (another project or package, e.g. a vendored copy), and `Packages/` directly below `dir`.
    static func collect(_ dir: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        guard let e = fm.enumerator(atPath: dir) else { return [] }
        while let rel = e.nextObject() as? String {
            let last = (rel as NSString).lastPathComponent
            if e.fileAttributes?[.type] as? FileAttributeType == .typeDirectory {
                let full = (dir as NSString).appendingPathComponent(rel)
                if last.hasPrefix(".") || rel == packagesFolder || fm.fileExists(atPath: (full as NSString).appendingPathComponent(STManifest.fileName)) {
                    e.skipDescendants()
                }
                continue
            }
            if rel.hasSuffix(".st"), !last.hasPrefix(".") { out.append(rel) }
        }
        out.sort()
        return out.map { (dir as NSString).appendingPathComponent($0) }
    }

    /// The application's files: see `collect`; a top-level `main.st` last.
    public static func applicationFiles(root: String) -> [String] {
        var files = collect(root)
        let main = (root as NSString).appendingPathComponent("main.st")
        if let i = files.firstIndex(of: main) { files.append(files.remove(at: i)) }
        return files
    }

    /// A package's files (no special `main.st`: packages apply definitions only).
    public static func packageFiles(_ p: STPackageFolder) -> [String] { collect(p.path) }

    /// The folders below `<root>/Packages/`, sorted by name, and the manifests that could not be read.
    public static func packageFolders(root: String) -> ([STPackageFolder], [STPackageError]) {
        let dir = (root as NSString).appendingPathComponent(packagesFolder)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir) else { return ([], []) }
        var out: [STPackageFolder] = [], errors: [STPackageError] = []
        for n in names.sorted() where !n.hasPrefix(".") {
            let path = (dir as NSString).appendingPathComponent(n)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { continue }
            do {
                let m = try STManifest.read(directory: path, display: "\(packagesFolder)/\(n)/\(STManifest.fileName)")
                out.append(STPackageFolder(name: n, path: path, manifest: m))
            } catch let e as STPackageError { errors.append(e) } catch {}
        }
        return (out, errors)
    }

    /// Dependency order: a package comes after the packages it depends on; otherwise by name. A package in a cycle,
    /// with a dependency missing from `Packages/`, or depending on such a package is left out, with an error.
    public static func ordered(_ packages: [STPackageFolder]) -> ([STPackageFolder], [STPackageError]) {
        let r = ordered(packages, notInstalled: [])
        return (r.order, r.errors)
    }

    /// As `ordered(_:)`; packages left out only because they depend (directly or not) on one of `notInstalled`
    /// get no error of their own but are answered in `skipped` (the caller reports the missing packages once).
    static func ordered(_ packages: [STPackageFolder], notInstalled: Set<String>)
        -> (order: [STPackageFolder], errors: [STPackageError], skipped: [String]) {
        let byName = Dictionary(packages.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var errors: [STPackageError] = []
        var bad = Set<String>(), quiet = Set<String>()
        for p in packages {
            let missing = p.dependencies.filter { byName[$0] == nil }
            if !missing.isEmpty {
                if missing.allSatisfy({ notInstalled.contains($0) }) { quiet.insert(p.name) } else {
                    errors.append(STPackageError("package \(p.name) depends on \(missing.joined(separator: ", ")), which \(missing.count == 1 ? "is" : "are") not in \(packagesFolder)/; run `stalk pkg install`"))
                }
                bad.insert(p.name)
            }
        }
        var order: [STPackageFolder] = []
        var done = Set<String>()
        var pending = packages.filter { !bad.contains($0.name) }
        while !pending.isEmpty {
            var progressed = false
            var i = 0
            while i < pending.count {
                let p = pending[i]
                let badDeps = p.dependencies.filter { bad.contains($0) }
                if !badDeps.isEmpty {
                    if badDeps.allSatisfy({ quiet.contains($0) }) { quiet.insert(p.name) } else {
                        errors.append(STPackageError("package \(p.name) is not loaded: it depends on \(badDeps.joined(separator: ", ")), which could not be loaded"))
                    }
                    bad.insert(p.name); pending.remove(at: i); progressed = true
                } else if p.dependencies.allSatisfy({ done.contains($0) }) {
                    order.append(p); done.insert(p.name); pending.remove(at: i); progressed = true
                } else { i += 1 }
            }
            if !progressed {
                let cycle = pending.map { $0.name }
                errors.append(STPackageError("packages depend on each other in a cycle: \(cycle.joined(separator: ", ")) (none of them is loaded)"))
                break
            }
        }
        return (order, errors, quiet.sorted())
    }

    /// Packages named by `stalk.lock` (or, without a lock, by the dependencies of `stalk.json`) whose folder is
    /// missing from `Packages/`, and the file that names them. Unreadable files are left to their own errors.
    static func notInstalled(root: String) -> (names: [String], listedIn: String) {
        let names: [String], listedIn: String
        if FileManager.default.fileExists(atPath: (root as NSString).appendingPathComponent(STLockfile.fileName)) {
            guard let l = try? STLockfile.read(directory: root) else { return ([], "") }
            names = Array(l.packages.keys); listedIn = STLockfile.fileName
        } else {
            guard let m = (try? STManifest.read(directory: root)) ?? nil else { return ([], "") }
            names = Array(m.dependencies.keys); listedIn = STManifest.fileName
        }
        let dir = (root as NSString).appendingPathComponent(packagesFolder)
        var isDir: ObjCBool = false
        let missing = names.filter {
            !(FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent($0), isDirectory: &isDir) && isDir.boolValue)
        }
        return (missing.sorted(), listedIn)
    }

    /// The package a file belongs to (`Packages/<name>/…` below the root), if any. Paths are resolved by the caller.
    public static func packageName(ofFile file: String, root: String) -> String? {
        guard file.hasPrefix(root + "/") else { return nil }
        let comps = file.dropFirst(root.count + 1).split(separator: "/")
        return comps.count >= 3 && comps[0] == packagesFolder ? String(comps[1]) : nil
    }

    /// Every file loaded for a project: the application's, then the packages' (the IDE's file list).
    public static func allFiles(root: String) -> [String] {
        applicationFiles(root: root) + packageFolders(root: root).0.flatMap { packageFiles($0) }
    }
}

/// What a project load consists of, in order: packages (dependency order), then the application.
struct ProjectLoadPlan {
    var packages: [(folder: STPackageFolder, files: [String])] = []
    var appFiles: [String] = []
    var problems: [STPackageError] = []
    /// Packages that require another s-talk version (reported as warnings; they are loaded).
    var warnings: [String] = []

    init(root: String) {
        let (folders, readErrors) = STProjectLayout.packageFolders(root: root)
        let (missing, listedIn) = STProjectLayout.notInstalled(root: root)
        let (order, orderErrors, skipped) = STProjectLayout.ordered(folders, notInstalled: Set(missing))
        problems = readErrors + orderErrors
        if !missing.isEmpty {
            let one = missing.count == 1
            var text = "package\(one ? "" : "s") \(missing.joined(separator: ", ")) \(one ? "is" : "are") not installed (\(one ? "it is" : "they are") listed in \(listedIn))"
            if !skipped.isEmpty {
                text += ", so \(skipped.joined(separator: ", ")) \(skipped.count == 1 ? "is" : "are") not loaded either"
            }
            problems.insert(STPackageError(text + "; run `stalk pkg install`"), at: 0)
        }
        packages = order.map { ($0, STProjectLayout.packageFiles($0)) }
        appFiles = STProjectLayout.applicationFiles(root: root)
        for f in order {
            if let r = f.manifest?.stalk, !r.contains(STalkVersion.current) {
                warnings.append("package \(f.name) requires s-talk \(r.text) (this is \(STalkVersion.current))")
            }
        }
    }

    var allFiles: [String] { packages.flatMap { $0.files } + appFiles }
}

extension STInterpreter {
    /// Runs the files of the packages (definitions only, dependency order) and answers the application's units still
    /// to run. `units` are all compiled units that passed the collision check. Errors go to `report`;
    /// a package whose files cannot be ordered is reported and skipped.
    func runPackages(_ plan: ProjectLoadPlan, units: [CompiledUnit], report: (STError) throws -> Void) throws -> [CompiledUnit] {
        var byPath: [String: CompiledUnit] = [:]
        for u in units { if let p = u.source.path { byPath[p] = u } }
        for (folder, files) in plan.packages {
            let mine = files.compactMap { byPath[$0] }
            let order: [CompiledUnit]
            do { order = try loadOrder(mine, mainLast: false) } catch let e as STError { try report(e); continue }
            for u in order {
                do { try runFile(u, definitionsOnly: true) } catch let e as STError { try report(e); continue }
                let skipped = u.plainStatementCount
                if skipped > 0 {
                    transcriptOutput("\(u.source.name) in package \(folder.name): \(skipped) top-level statement\(skipped == 1 ? "" : "s") not run\n")
                }
            }
        }
        return plan.appFiles.compactMap { byPath[$0] }
    }

    /// `sys packageDirectory: 'Name'`: `Packages/Name` of the loaded project (the one of the current file first).
    public func packageDirectory(_ name: String) throws -> String {
        let rel = (STProjectLayout.packagesFolder as NSString).appendingPathComponent(name)
        var roots = loadGroups.keys.sorted()
        if let f = currentFile, let g = loadGroup(containing: resolvedPath(f)) { roots.insert(g.root, at: 0) }
        roots.append(resolvedPath(currentDirectory))
        var isDir: ObjCBool = false
        for r in roots {
            let d = (r as NSString).appendingPathComponent(rel)
            if stIsValidPackageName(name), FileManager.default.fileExists(atPath: d, isDirectory: &isDir), isDir.boolValue { return d }
        }
        throw makeError(STRuntimeError.self, "no package named '\(name)' (\(rel)) in the loaded project")
    }

    /// The package of a file being loaded (`Packages/<name>/…` of a load group), if any.
    func packageOwning(file: String) -> String? {
        guard !loadGroups.isEmpty else { return nil }
        let full = resolvedPath(file)
        guard let g = loadGroup(containing: full) else { return nil }
        return STProjectLayout.packageName(ofFile: full, root: g.root)
    }

    /// The extension methods of a package file that would replace a method the Objective-C class itself implements
    /// (STAGE7-PACKAGES-DESIGN 8.3). The one test for this: the loader (`checkPackageReplacements`) and the plan of a
    /// package change (`packagePreview`) both use it. Classes defined in Smalltalk (by a package or the application)
    /// and classes that do not exist yet are not Objective-C classes here. Main thread (reads the class registry).
    func cocoaReplacements(_ unit: CompiledUnit, package: String) -> [STCocoaReplacement] {
        var out: [STCocoaReplacement] = []
        for d in unit.definitions where d.isExtension {
            guard let cls = (globals[d.name]?.value).flatMap({ object_isClass($0) ? asClass($0) : nil }) ?? NSClassFromString(d.name) else { continue }
            let info = STClassRegistry.shared.info(cls)
            if info?.isSmalltalkDefined == true { continue }
            for m in d.methods {
                let ours = m.isClassSide ? info?.metaTrampolines[m.selector] : info?.trampolines[m.selector]
                if ours != nil || (!m.isClassSide && info?.autoSetters.contains(m.selector) == true) { continue }
                let target: AnyClass = m.isClassSide ? object_getClass(cls)! : cls
                if classImplementsDirectly(target, NSSelectorFromString(m.selector)) {
                    let (l, c) = unit.source.lineColumn(m.selectorStart)
                    out.append(STCocoaReplacement(className: d.name, selector: m.selector, classSide: m.isClassSide,
                                                  package: package, file: unit.source.path ?? unit.source.name, line: l, column: c))
                }
            }
        }
        return out
    }

    /// Before a package file runs: the first Cocoa replacement (`cocoaReplacements`) is an error, raised before
    /// anything of the file is applied.
    func checkPackageReplacements(_ unit: CompiledUnit, package: String) throws {
        if let r = cocoaReplacements(unit, package: package).first { throw r.error }
    }

    func packageReplacementMessage(_ cls: String, _ sel: String, _ classSide: Bool, _ package: String) -> String {
        STCocoaReplacement.message(cls, sel, classSide, package)
    }

    /// The Cocoa replacements of the packages installed in `Packages/` of `dir` (`stalk pkg check`). Nothing runs.
    public func cocoaReplacements(inDirectory dir: String) throws -> [STCocoaReplacement] {
        let full = resolvedPath(absolutePath(dir))
        var out: [STCocoaReplacement] = []
        for (folder, files) in ProjectLoadPlan(root: full).packages {
            for f in files { out += cocoaReplacements(try compileFile(f), package: folder.name) }
        }
        return out
    }
}

/// A package extension method that would replace a method an Objective-C class itself implements (not allowed).
public struct STCocoaReplacement {
    public let className: String
    public let selector: String
    public let classSide: Bool
    public let package: String
    public let file: String
    public let line: Int
    public let column: Int

    /// `-[NSString length]` / `+[NSString string]`.
    public var methodName: String { "\(classSide ? "+" : "-")[\(className) \(selector)]" }
    public var message: String { STCocoaReplacement.message(className, selector, classSide, package) }
    /// The error the loader raises (file, line and column of the selector).
    public var error: STSyntaxError { syntaxError(message, line: line, column: column, file: file) }

    static func message(_ cls: String, _ sel: String, _ classSide: Bool, _ package: String) -> String {
        "\(classSide ? "+" : "-")[\(cls) \(sel)] would replace an existing Objective-C method; packages may not do that (package \(package))"
    }
}

/// True if the class itself (not a superclass) has a method for the selector.
func classImplementsDirectly(_ cls: AnyClass, _ sel: Selector) -> Bool {
    var n: UInt32 = 0
    guard let list = class_copyMethodList(cls, &n) else { return false }
    defer { free(list) }
    for i in 0..<Int(n) where method_getName(list[i]) == sel { return true }
    return false
}
