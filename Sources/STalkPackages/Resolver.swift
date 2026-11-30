import Foundation
import STalkCore

/// Which packages an operation may move to another version (the others keep their locked version).
public enum STUpdateScope: Equatable {
    case none
    case all
    case only(Set<String>)
    func includes(_ name: String) -> Bool {
        switch self { case .none: return false; case .all: return true; case .only(let s): return s.contains(name) }
    }
}

/// A package chosen by the resolver, with its contents (in the cache, a local folder, or the installed copy).
public struct STResolvedPackage {
    public let name: String
    /// The request (paths and local ZIP files absolute).
    public let source: STDependencySource
    /// What the lock records as the location.
    public let lockLocation: STLockEntry.Location
    public let version: STSemVer?
    public let commit: String?
    public let archiveSha256: String?
    /// The contents.
    public let directory: String
    public let manifest: STManifest?
    /// The installed `Packages/<name>` is used as it is (the locked version, nothing fetched).
    public let reused: Bool
    /// The lock entry it was chosen from, if the lock was followed.
    public let lockedEntry: STLockEntry?
    /// Base folder for relative `path` / `zip` dependencies of this package (packages from a local folder only).
    let base: String?

    func sameChoice(_ o: STResolvedPackage) -> Bool {
        source.identity == o.source.identity && version == o.version && commit == o.commit && archiveSha256 == o.archiveSha256
    }
}

extension STDependencySource {
    /// Two requests for one package must have the same identity.
    var identity: String {
        if case .gitRev(let u, let r) = self { return "git \(u) rev \(r)" }
        return location
    }
}

/// One request: who asks for which source.
struct Requirement {
    let requester: String
    let source: STDependencySource
    let lockLocation: STLockEntry.Location
    let base: String?
}

/// Version resolution (STAGE7-PACKAGES-DESIGN 4.4): collect every request per package, take the newest tag that
/// satisfies all ranges, read the chosen packages' dependencies, repeat until nothing changes. No backtracking.
final class Resolver {
    let root: String
    let manifest: STManifest
    let lock: STLockfile?
    let scope: STUpdateScope
    let fetcher: STPackageFetching
    let cancellation: STPackageCancellation
    /// The installed folder of a package, if it may be used for this lock entry as it is.
    let reusable: (String, STLockEntry) -> String?
    var progress: (String) -> Void = { _ in }

    init(root: String, manifest: STManifest, lock: STLockfile?, scope: STUpdateScope, fetcher: STPackageFetching,
         cancellation: STPackageCancellation, reusable: @escaping (String, STLockEntry) -> String?) {
        self.root = root; self.manifest = manifest; self.lock = lock; self.scope = scope; self.fetcher = fetcher
        self.cancellation = cancellation; self.reusable = reusable
    }

    var appLabel: String { manifest.name.map { "\($0) (the application)" } ?? "the application" }

    func resolve() throws -> [String: STResolvedPackage] {
        var selected: [String: STResolvedPackage] = [:]
        for _ in 0..<64 {
            try cancellation.check()
            let reqs = try requirements(selected)
            var next: [String: STResolvedPackage] = [:]
            var errors: [String] = []
            for name in reqs.keys.sorted() {
                do { next[name] = try choose(name, reqs[name]!, previous: selected[name]) } catch let e as STPackageError { errors.append(e.message) }
            }
            if !errors.isEmpty { throw STPackageError(errors.joined(separator: "\n")) }
            let settled = next.count == selected.count && next.allSatisfy { k, v in selected[k].map { $0.sameChoice(v) } ?? false }
            selected = next
            if settled { break }
        }
        let wrong = selected.values.sorted { $0.name < $1.name }.compactMap { p -> String? in
            guard let r = p.manifest?.stalk, !r.contains(STalkVersion.current) else { return nil }
            return "\(p.name) \(p.version.map { "\($0)" } ?? "") requires s-talk \(r.text); this is s-talk \(STalkVersion.current)"
        }
        if !wrong.isEmpty { throw STPackageError(wrong.joined(separator: "\n")) }
        if let r = manifest.stalk, !r.contains(STalkVersion.current) {
            throw STPackageError("stalk.json requires s-talk \(r.text); this is s-talk \(STalkVersion.current)")
        }
        return selected
    }

    /// Requests of the application and of the chosen packages reachable from it.
    private func requirements(_ selected: [String: STResolvedPackage]) throws -> [String: [Requirement]] {
        var out: [String: [Requirement]] = [:]
        func add(_ m: STManifest, requester: String, base: String?, fromApp: Bool) throws -> [String] {
            for (name, src) in m.dependencies {
                out[name, default: []].append(try requirement(src, requester: requester, base: base, fromApp: fromApp))
            }
            return Array(m.dependencies.keys)
        }
        var queue = try add(manifest, requester: appLabel, base: root, fromApp: true)
        var seen = Set<String>()
        while let n = queue.popLast() {
            guard seen.insert(n).inserted, let s = selected[n], let m = s.manifest else { continue }
            queue += try add(m, requester: "\(n) \(s.version.map { "\($0)" } ?? "")".trimmingCharacters(in: .whitespaces), base: s.base, fromApp: false)
        }
        return out
    }

    private func requirement(_ src: STDependencySource, requester: String, base: String?, fromApp: Bool) throws -> Requirement {
        func local(_ p: String, _ kind: String) throws -> (String, String) {
            let e = (p as NSString).expandingTildeInPath
            if !e.hasPrefix("/") && base == nil {
                throw STPackageError("\(requester) uses a relative \(kind) dependency (\(p)); only the application and packages from a local folder may")
            }
            let abs = FileOps.absolute(p, base: base ?? root)
            return (abs, fromApp ? p : FileOps.relative(abs, from: root))
        }
        switch src {
        case .git(let u, _), .gitRev(let u, _):
            let rev: String? = { if case .gitRev(_, let r) = src { return r }; return nil }()
            return Requirement(requester: requester, source: src, lockLocation: .git(u, rev: rev), base: nil)
        case .zip(let z):
            if z.hasPrefix("http://") || z.hasPrefix("https://") { return Requirement(requester: requester, source: src, lockLocation: .zip(z), base: nil) }
            let (abs, text) = try local(z, "zip")
            return Requirement(requester: requester, source: .zip(abs), lockLocation: .zip(text), base: nil)
        case .path(let p):
            let (abs, text) = try local(p, "path")
            return Requirement(requester: requester, source: .path(abs), lockLocation: .path(text), base: abs)
        }
    }

    /// The lock entry of a package if it was made for the same location and still satisfies every request.
    private func lockedEntry(_ name: String, _ reqs: [Requirement]) -> STLockEntry? {
        guard !scope.includes(name), let e = lock?.packages[name] else { return nil }
        let first = reqs[0].source
        switch (e.location, first) {
        case (.git(let u, nil), .git(let u2, _)):
            guard u == u2, let v = e.version else { return nil }
            return reqs.allSatisfy { if case .git(_, let r) = $0.source { return r.contains(v) }; return false } ? e : nil
        case (.git(let u, let rev?), .gitRev(let u2, let rev2)): return u == u2 && rev == rev2 ? e : nil
        case (.zip(let z), .zip(let z2)):
            let abs = z.hasPrefix("http://") || z.hasPrefix("https://") ? z : FileOps.absolute(z, base: root)
            return abs == z2 ? e : nil
        case (.path(let p), .path(let p2)): return FileOps.absolute(p, base: root) == p2 ? e : nil
        default: return nil
        }
    }

    private func choose(_ name: String, _ reqs: [Requirement], previous earlier: STResolvedPackage?) throws -> STResolvedPackage {
        try cancellation.check()
        let identities = Set(reqs.map { $0.source.identity })
        if identities.count > 1 {
            let lines = reqs.map { "  \($0.requester): \($0.source.description)" }.sorted()
            throw STPackageError("\(name) is required from different sources:\n" + lines.joined(separator: "\n"))
        }
        let src = reqs[0].source
        let previous = earlier?.source.identity == src.identity ? earlier : nil
        // The application's spelling of the location goes into the lock.
        let lockLocation = (reqs.first { $0.requester == appLabel } ?? reqs[0]).lockLocation
        let base = reqs[0].base
        let locked = lockedEntry(name, reqs)
        if let e = locked, let dir = reusable(name, e) {
            return STResolvedPackage(name: name, source: src, lockLocation: lockLocation, version: e.version, commit: e.commit,
                                     archiveSha256: e.archiveSha256, directory: dir, manifest: try readManifest(name, dir, src),
                                     reused: true, lockedEntry: e, base: base)
        }
        func make(_ dir: String, version: STSemVer?, commit: String?, archive: String?) throws -> STResolvedPackage {
            let m = try readManifest(name, dir, src)
            return STResolvedPackage(name: name, source: src, lockLocation: lockLocation, version: version ?? m?.version ?? STSemVer(0, 0, 0),
                                     commit: commit, archiveSha256: archive, directory: dir, manifest: m, reused: false, lockedEntry: locked, base: base)
        }
        switch src {
        case .git(let url, _):
            let target: (version: STSemVer, ref: String, commit: String?)
            if let e = locked, let v = e.version, let c = e.commit {
                target = (v, c, c)
            } else {
                let all = try fetcher.gitVersions(url)
                let ok = all.filter { g in reqs.allSatisfy { if case .git(_, let r) = $0.source { return r.contains(g.version) }; return false } }
                guard let best = ok.last else {
                    var lines = reqs.map { r -> String in
                        if case .git(_, let range) = r.source { return "  \(r.requester) requires \(range.text)" }
                        return "  \(r.requester): \(r.source)"
                    }.sorted()
                    lines.append("  available versions: " + (all.isEmpty ? "none (the repository has no version tags such as v1.0.0)" : all.map { "\($0.version)" }.joined(separator: ", ")))
                    throw STPackageError("no version of \(name) satisfies every requirement:\n" + lines.joined(separator: "\n"))
                }
                target = (best.version, "refs/tags/" + best.tag, best.commit)
            }
            if let p = previous, p.version == target.version, target.commit == nil || p.commit == target.commit { return p }
            progress("fetching \(name) \(target.version)")
            let (dir, commit) = try fetcher.fetchGit(url, ref: target.ref, expectedCommit: target.commit)
            if let expected = target.commit, expected != commit {
                throw STPackageError("\(name) \(target.version): the tag points to \(expected) but \(commit) was fetched")
            }
            return try make(dir, version: target.version, commit: commit, archive: nil)
        case .gitRev(let url, let rev):
            if let p = previous { return p }
            progress("fetching \(name) at \(rev)")
            let (dir, commit) = try fetcher.fetchGit(url, ref: locked?.commit ?? rev, expectedCommit: locked?.commit)
            return try make(dir, version: nil, commit: commit, archive: nil)
        case .zip(let z):
            if let p = previous { return p }
            progress("fetching \(name) (\((z as NSString).lastPathComponent))")
            let (dir, sha) = try fetcher.fetchZip(z)
            if let e = locked, let want = e.archiveSha256, want != sha {
                throw STPackageError("the ZIP archive of \(name) (\(z)) changed since stalk.lock was written; run `stalk pkg update \(name)` to accept the new contents")
            }
            return try make(dir, version: nil, commit: nil, archive: sha)
        case .path(let p):
            if let prev = previous { return prev }
            guard FileOps.isDirectory(p) else { throw STPackageError("\(name): the folder \(p) does not exist") }
            if FileOps.standardized(p).hasPrefix(FileOps.standardized((root as NSString).appendingPathComponent(STProjectLayout.packagesFolder)) + "/") {
                throw STPackageError("\(name): a folder inside Packages/ cannot be a path source; move it out of Packages/ first")
            }
            return try make(p, version: nil, commit: nil, archive: nil)
        }
    }

    private func readManifest(_ name: String, _ dir: String, _ src: STDependencySource) throws -> STManifest? {
        let m = try STManifest.read(directory: dir, display: "\(name)/\(STManifest.fileName)")
        if let n = m?.name, n != name {
            throw STPackageError("the package from \(src) calls itself \(n) in its stalk.json, but it is required as \(name)")
        }
        return m
    }
}
