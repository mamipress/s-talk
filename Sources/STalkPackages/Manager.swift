import Foundation
import STalkCore

/// What `stalk pkg add` was given.
public struct STAddRequest {
    /// A Git URL, a ZIP URL or file, or a folder (absolute, or relative to the project).
    public var location: String
    public var version: String?
    public var rev: String?
    public var name: String?
    public init(location: String, version: String? = nil, rev: String? = nil, name: String? = nil) {
        self.location = location; self.version = version; self.rev = rev; self.name = name
    }
}

/// Package operations on one project, in three steps so that a GUI can show the plan before anything changes:
///
/// 1. `prepare…` (any thread, no interpreter): resolve, fetch into the cache, build the complete new `Packages/`
///    folder, `stalk.json` and `stalk.lock` in a staging folder next to the project.
/// 2. `plan(_:interpreter:)` (main thread: it parses the staged files with the interpreter): collisions of the
///    would-be project, package methods that would replace Objective-C methods, new classes, extensions of existing classes.
/// 3. `apply(_:)` (any thread): swaps the staged files in, or `discard(_:)`. A plan with collisions or
///    replacements of Objective-C methods is refused.
///
/// The project is not touched before `apply`.
public final class STPackageManager {
    public let root: String
    public let fetcher: STPackageFetching
    public let cancellation: STPackageCancellation
    /// Replace locally modified or unmanaged package folders instead of refusing.
    public var force = false
    /// Progress messages (called on the thread doing the work).
    public var progress: (String) -> Void = { _ in }

    public init(root: String, fetcher: STPackageFetching? = nil, cacheDirectory: String? = nil,
                cancellation: STPackageCancellation = STPackageCancellation()) {
        self.root = FileOps.standardized((root as NSString).resolvingSymlinksInPath)
        self.cancellation = cancellation
        if let f = fetcher { self.fetcher = f } else {
            let f = STPackageFetcher(cacheDirectory: cacheDirectory ?? STPackageFetcher.defaultCacheDirectory, cancellation: cancellation)
            self.fetcher = f
        }
    }

    var packagesDir: String { (root as NSString).appendingPathComponent(STProjectLayout.packagesFolder) }

    func readManifest(required: Bool) throws -> STManifest {
        if let m = try STManifest.read(directory: root, display: STManifest.fileName) { return m }
        if required { throw STPackageError("no stalk.json in \(root); add a package with `stalk pkg add` first") }
        return STManifest()
    }

    func readLock() throws -> STLockfile? { try STLockfile.read(directory: root, display: STLockfile.fileName) }

    private func say(_ s: String) {
        progress(s)
    }

    // MARK: operations

    /// Makes `Packages/` match `stalk.json` and `stalk.lock` (locked versions; missing packages fetched).
    public func prepareInstall() throws -> STPreparedChange {
        try prepare(manifest: readManifest(required: true), scope: .none, install: true, manifestChanged: false)
    }

    /// Moves the named packages (all when empty) to the newest versions their ranges allow.
    public func prepareUpdate(_ names: [String]) throws -> STPreparedChange {
        let m = try readManifest(required: true)
        let lock = try readLock()
        for n in names where m.dependencies[n] == nil && lock?.packages[n] == nil {
            throw STPackageError("\(n) is not a package of this project")
        }
        return try prepare(manifest: m, scope: names.isEmpty ? .all : .only(Set(names)), install: false, manifestChanged: false)
    }

    /// Adds a dependency to `stalk.json` and installs it.
    public func prepareAdd(_ r: STAddRequest) throws -> STPreparedChange {
        var m = try readManifest(required: false)
        let (name, source) = try sourceForAdd(r)
        if let old = m.dependencies[name] {
            throw STPackageError("\(name) is already a dependency (\(old)); remove it first, or use `stalk pkg update \(name)`")
        }
        m.dependencies[name] = source
        return try prepare(manifest: m, scope: .only([name]), install: false, manifestChanged: true)
    }

    /// Removes a dependency of the application (an error while another package still requires it).
    public func prepareRemove(_ name: String) throws -> STPreparedChange {
        var m = try readManifest(required: true)
        guard m.dependencies[name] != nil else {
            throw STPackageError("\(name) is not a dependency in stalk.json")
        }
        m.dependencies[name] = nil
        return try prepare(manifest: m, scope: .none, install: false, manifestChanged: true, removing: name)
    }

    /// Decides the name and the manifest entry for `add`. Git and ZIP sources are fetched to read the package's name.
    func sourceForAdd(_ r: STAddRequest) throws -> (String, STDependencySource) {
        if r.version != nil && r.rev != nil { throw STPackageError("give either --version or --rev, not both") }
        if let v = r.version, STVersionRange(v) == nil { throw STPackageError("'\(v)' is not a version range (^1.2.0, ~1.2.0, >=1.0 or 1.2.3)") }
        let loc = r.location
        let isURL = loc.contains("://") || loc.hasPrefix("git@")
        let abs = isURL ? loc : FileOps.standardized((FileOps.absolute(loc, base: root) as NSString).resolvingSymlinksInPath)
        func named(_ fromManifest: String?, _ fallback: String) throws -> String {
            let n = r.name ?? fromManifest ?? fallback
            guard stIsValidPackageName(n) else { throw STPackageError("'\(n)' is not a valid package name; give one with --name") }
            if let m = fromManifest, r.name != nil, m != n { throw STPackageError("the package calls itself \(m) in its stalk.json; it cannot be added as \(n)") }
            return n
        }
        let stem = { (s: String) -> String in
            var b = (s as NSString).lastPathComponent
            for ext in [".git", ".zip", ".ZIP"] where b.hasSuffix(ext) { b.removeLast(ext.count) }
            return b
        }
        if !isURL && FileOps.isDirectory(abs) {
            if r.version != nil || r.rev != nil { throw STPackageError("--version and --rev are only for git packages") }
            let m = try STManifest.read(directory: abs, display: "\(loc)/\(STManifest.fileName)")
            return (try named(m?.name, stem(abs)), .path(FileOps.relative(abs, from: root)))
        }
        if loc.lowercased().hasSuffix(".zip") {
            if r.version != nil || r.rev != nil { throw STPackageError("--version and --rev are only for git packages") }
            if !isURL && !FileManager.default.fileExists(atPath: abs) { throw STPackageError("no such file or folder: \(loc)") }
            say("reading \(loc)")
            let (dir, _) = try fetcher.fetchZip(abs)
            let m = try STManifest.read(directory: dir, display: "\(stem(loc))/\(STManifest.fileName)")
            return (try named(m?.name, stem(loc)), .zip(isURL ? loc : FileOps.relative(abs, from: root)))
        }
        if !isURL && !loc.hasPrefix("file:") { throw STPackageError("no such file or folder: \(loc) (a Git repository needs a URL such as https://… or file://…)") }
        // Git: find the version (or rev) to read the package's name from.
        if let rev = r.rev {
            if let n = r.name { _ = try named(nil, n); return (n, .gitRev(url: loc, rev: rev)) }
            let (dir, _) = try fetcher.fetchGit(loc, ref: rev, expectedCommit: nil)
            let m = try STManifest.read(directory: dir, display: STManifest.fileName)
            return (try named(m?.name, stem(loc)), .gitRev(url: loc, rev: rev))
        }
        let all = try fetcher.gitVersions(loc)
        let range: STVersionRange
        if let v = r.version { range = STVersionRange(v)! } else {
            guard let newest = all.last else { throw STPackageError("\(loc) has no version tags (such as v1.0.0); give a commit or branch with --rev") }
            range = STVersionRange("^\(newest.version)")!
        }
        guard let pick = all.last(where: { range.contains($0.version) }) else {
            throw STPackageError("no version of \(loc) satisfies \(range.text); available: \(all.isEmpty ? "none" : all.map { "\($0.version)" }.joined(separator: ", "))")
        }
        if let n = r.name { _ = try named(nil, n); return (n, .git(url: loc, range: range)) }
        let (dir, _) = try fetcher.fetchGit(loc, ref: "refs/tags/" + pick.tag, expectedCommit: pick.commit)
        let m = try STManifest.read(directory: dir, display: STManifest.fileName)
        return (try named(m?.name, stem(loc)), .git(url: loc, range: range))
    }

    // MARK: resolve and stage

    func prepare(manifest: STManifest, scope: STUpdateScope, install: Bool, manifestChanged: Bool, removing: String? = nil) throws -> STPreparedChange {
        let oldLock = try readLock()
        let fm = FileManager.default
        // Installed folders and their state against the old lock.
        let (folders, readErrors) = STProjectLayout.packageFolders(root: root)
        if let e = readErrors.first, !force { throw e }
        var modified = Set<String>(), unmanaged = Set<String>()
        for f in folders {
            if let e = oldLock?.packages[f.name] {
                if (try? STPackageHash.of(directory: f.path)) != e.sha256 { modified.insert(f.name) }
            } else { unmanaged.insert(f.name) }
        }
        say("resolving")
        let resolver = Resolver(root: root, manifest: manifest, lock: oldLock, scope: scope, fetcher: fetcher, cancellation: cancellation) { name, entry in
            let dir = (self.packagesDir as NSString).appendingPathComponent(name)
            guard FileOps.isDirectory(dir) else { return nil }
            if !modified.contains(name) { return dir }
            // Modified locally: kept as it is unless this operation must restore it (install) or --force.
            return install || self.force ? nil : dir
        }
        resolver.progress = { [weak self] in self?.say($0) }
        let resolved = try resolver.resolve()
        if let gone = removing, resolved[gone] != nil {
            let by = resolved.values.filter { $0.manifest?.dependencies[gone] != nil }.map { $0.name }.sorted()
            throw STPackageError("\(gone) is still required by \(by.joined(separator: ", ")); remove \(by.count == 1 ? "it" : "them") first")
        }
        // Folders that would be replaced or dropped although they hold local work.
        if !force {
            for n in modified.sorted() where resolved[n].map({ !$0.reused }) ?? true {
                throw STPackageError("Packages/\(n) was modified locally (it differs from stalk.lock); use --force to discard the changes")
            }
            for n in unmanaged.sorted() {
                throw STPackageError("Packages/\(n) is not in stalk.lock (copied by hand?); move it out of Packages/ or use --force to replace it")
            }
        }
        try cancellation.check()
        // Stage the complete new Packages/ folder next to the project.
        let parent = (root as NSString).deletingLastPathComponent
        let staging = try FileOps.makeTemporaryDirectory(in: parent, prefix: ".\((root as NSString).lastPathComponent).stalk-pkg-")
        do {
            let stagedPackages = (staging as NSString).appendingPathComponent(STProjectLayout.packagesFolder)
            try fm.createDirectory(atPath: stagedPackages, withIntermediateDirectories: true)
            var lock = STLockfile()
            var changes: [STPackageChange] = []
            var notes: [String] = []
            for name in resolved.keys.sorted() {
                try cancellation.check()
                let r = resolved[name]!
                let dst = (stagedPackages as NSString).appendingPathComponent(name)
                let entry: STLockEntry
                if r.reused, let old = r.lockedEntry {
                    try FileOps.copyTree(r.directory, dst)
                    entry = old
                    if modified.contains(name) { notes.append("Packages/\(name) is modified locally; kept as it is") }
                } else {
                    say("installing \(name)")
                    try FileOps.copyPackage(name: name, from: r.directory, to: dst)
                    let sha = try STPackageHash.of(directory: dst)
                    if let le = r.lockedEntry, le.sha256 != sha {
                        if case .path = r.source {
                            notes.append("\(name): the folder \(r.lockLocation.text) changed since stalk.lock was written; the lock records the new contents")
                        } else {
                            throw STPackageError("\(name) \(r.version.map { "\($0)" } ?? ""): the fetched files differ from stalk.lock (sha256 \(sha), expected \(le.sha256))")
                        }
                    }
                    entry = STLockEntry(location: r.lockLocation, version: r.version, commit: r.commit, sha256: sha, archiveSha256: r.archiveSha256)
                }
                lock.packages[name] = entry
                let old = oldLock?.packages[name]
                let installed = folders.contains { $0.name == name }
                if old == nil {
                    changes.append(.init(name: name, kind: .add, from: nil, to: entry.versionText, source: entry.sourceDescription))
                } else if let o = old, o.location != entry.location || o.version != entry.version || o.commit != entry.commit || o.archiveSha256 != entry.archiveSha256 || (o.sha256 != entry.sha256 && !r.reused) {
                    changes.append(.init(name: name, kind: .update, from: o.versionText, to: entry.versionText, source: entry.sourceDescription))
                } else if !installed || (modified.contains(name) && !r.reused) {
                    changes.append(.init(name: name, kind: .reinstall, from: nil, to: entry.versionText, source: entry.sourceDescription))
                }
            }
            for (name, o) in (oldLock?.packages ?? [:]).sorted(by: { $0.key < $1.key }) where resolved[name] == nil {
                changes.append(.init(name: name, kind: .remove, from: o.versionText, to: nil, source: o.sourceDescription))
            }
            for n in unmanaged.sorted() where resolved[n] == nil { changes.append(.init(name: n, kind: .remove, from: nil, to: nil, source: "unmanaged folder")) }
            try manifest.write(directory: staging)
            try lock.write(directory: staging)
            return STPreparedChange(root: root, staging: staging, manifest: manifest, lock: lock, manifestChanged: manifestChanged,
                                    changes: changes, notes: notes)
        } catch {
            try? fm.removeItem(atPath: staging)
            throw error
        }
    }

    // MARK: plan and apply

    /// Main thread: parses the staged project (nothing runs).
    public func plan(_ p: STPreparedChange, interpreter: STInterpreter) throws -> STPackagePlan {
        dispatchPrecondition(condition: .onQueue(.main))
        let preview = try interpreter.packagePreview(root: root, packagesDirectory: p.stagedPackages)
        return STPackagePlan(prepared: p, preview: preview)
    }

    /// Writes `Packages/`, `stalk.json` and `stalk.lock`. Refuses a plan with collisions or Cocoa replacements
    /// (nothing is changed then).
    public func apply(_ plan: STPackagePlan) throws {
        let p = plan.prepared
        guard plan.canApply else {
            var why: [String] = []
            let n = plan.collisions.count, r = plan.cocoaReplacements.count
            if n > 0 { why.append("\(n) name collision\(n == 1 ? "" : "s")") }
            if r > 0 { why.append("\(r) replaced Objective-C method\(r == 1 ? "" : "s")") }
            throw STPackageError("the change was not applied: it would cause \(why.joined(separator: " and "))")
        }
        let fm = FileManager.default
        let target = packagesDir
        let newPackages = p.stagedPackages, oldPackages = (p.staging as NSString).appendingPathComponent("Packages.old")
        let hasNew = !((try? fm.contentsOfDirectory(atPath: newPackages)) ?? []).isEmpty
        let files = [STManifest.fileName, STLockfile.fileName].filter { $0 != STManifest.fileName || p.manifestChanged }
        var undo: [() -> Void] = []
        do {
            for f in files {
                let cur = (root as NSString).appendingPathComponent(f), keep = (p.staging as NSString).appendingPathComponent(f + ".old")
                if fm.fileExists(atPath: cur) {
                    try fm.copyItem(atPath: cur, toPath: keep)
                    undo.append { try? FileOps.rename(keep, cur) }
                } else {
                    undo.append { try? fm.removeItem(atPath: cur) }
                }
            }
            if fm.fileExists(atPath: target) {
                try FileOps.rename(target, oldPackages)
                undo.append { try? FileOps.rename(oldPackages, target) }
            }
            if hasNew {
                try FileOps.rename(newPackages, target)
                undo.append { try? FileOps.rename(target, newPackages) }
            }
            for f in files { try FileOps.rename((p.staging as NSString).appendingPathComponent(f), (root as NSString).appendingPathComponent(f)) }
        } catch {
            for u in undo.reversed() { u() }
            throw STPackageError("could not write the packages (nothing was changed): \(error)")
        }
        discard(p)
    }

    /// Removes the staging folder.
    public func discard(_ p: STPreparedChange) { try? FileManager.default.removeItem(atPath: p.staging) }
}

/// One line of a plan.
public struct STPackageChange: Equatable {
    public enum Kind: String { case add, update, remove, reinstall }
    public let name: String
    public let kind: Kind
    public let from: String?
    public let to: String?
    public let source: String

    public var summary: String {
        switch kind {
        case .add: return "add \(name) \(to ?? "") (\(source))"
        case .update: return from == to ? "update \(name) \(to ?? "") (new contents; \(source))" : "update \(name) \(from ?? "?") -> \(to ?? "?") (\(source))"
        case .remove: return "remove \(name)" + (from.map { " \($0)" } ?? "")
        case .reinstall: return "install \(name) \(to ?? "") (\(source))"
        }
    }
}

/// The result of step 1: a staging folder with the complete new state.
public final class STPreparedChange {
    public let root: String
    public let staging: String
    public let manifest: STManifest
    public let lock: STLockfile
    public let manifestChanged: Bool
    public let changes: [STPackageChange]
    /// Things worth telling (kept modifications, changed path sources).
    public let notes: [String]
    public var stagedPackages: String { (staging as NSString).appendingPathComponent(STProjectLayout.packagesFolder) }

    init(root: String, staging: String, manifest: STManifest, lock: STLockfile, manifestChanged: Bool, changes: [STPackageChange], notes: [String]) {
        self.root = root; self.staging = staging; self.manifest = manifest; self.lock = lock
        self.manifestChanged = manifestChanged; self.changes = changes; self.notes = notes
    }
}

/// The result of step 2: what the change would do to the project.
public struct STPackagePlan {
    public let prepared: STPreparedChange
    public let collisions: [STNameCollision]
    /// Package extension methods that would replace methods of Objective-C classes (blocking, like collisions).
    public let cocoaReplacements: [STCocoaReplacement]
    /// Classes defined by the packages that are added, updated or installed again: (package, class).
    public let newClasses: [(package: String, className: String)]
    /// Extensions of classes no package or application file defines (Cocoa classes, usually):
    /// (package, class — `NSString` or `NSString class`, selectors).
    public let extensionsOfExistingClasses: [(package: String, className: String, selectors: [String])]
    public let summaries: [String: STDefinitionSummary]
    public var canApply: Bool { collisions.isEmpty && cocoaReplacements.isEmpty }
    public var changes: [STPackageChange] { prepared.changes }

    init(prepared: STPreparedChange, preview: STPackagePreview) {
        self.prepared = prepared
        collisions = preview.collisions
        cocoaReplacements = preview.cocoaReplacements
        summaries = preview.summaries
        let touched = Set(prepared.changes.filter { $0.kind != .remove }.map { $0.name })
        let defined = preview.applicationClasses.union(preview.summaries.values.flatMap { $0.classes })
        var classes: [(String, String)] = [], exts: [(String, String, [String])] = []
        for name in preview.summaries.keys.sorted() where touched.contains(name) {
            let s = preview.summaries[name]!
            classes += s.classes.map { (name, $0) }
            for cls in s.extensions.keys.sorted() {
                let base = cls.hasSuffix(" class") ? String(cls.dropLast(6)) : cls
                if !defined.contains(base) { exts.append((name, cls, s.extensions[cls]!)) }
            }
        }
        newClasses = classes.map { (package: $0.0, className: $0.1) }
        extensionsOfExistingClasses = exts.map { (package: $0.0, className: $0.1, selectors: $0.2) }
    }
}

extension STLockEntry {
    var versionText: String {
        if let v = version, case .git(_, nil) = location { return "\(v)" }
        if let c = commit { return (version.map { "\($0) " } ?? "") + "@" + String(c.prefix(10)) }
        return version.map { "\($0)" } ?? "-"
    }
}

extension STLockEntry.Location {
    var text: String {
        switch self { case .git(let u, _): return u; case .zip(let z): return z; case .path(let p): return p }
    }
}
