import Foundation
import STalkCore

extension STPackageManager {
    /// Newer versions the version ranges allow, by package name (Git packages chosen by a range only; `rev`, ZIP and
    /// folder sources are not checked). Lists the tags of each repository (network); fetches nothing else and
    /// changes nothing. Any thread.
    public func availableUpdates() throws -> [String: STSemVer] {
        let manifest = try readManifest(required: false)
        guard let lock = try readLock() else { return [:] }
        // Ranges per name: the application's and those of the installed packages.
        var ranges: [String: [STVersionRange]] = [:]
        func collect(_ m: STManifest) {
            for (n, src) in m.dependencies { if case .git(_, let r) = src { ranges[n, default: []].append(r) } }
        }
        collect(manifest)
        for f in STProjectLayout.packageFolders(root: root).0 { if let m = f.manifest { collect(m) } }
        var out: [String: STSemVer] = [:]
        for name in lock.packages.keys.sorted() {
            try cancellation.check()
            guard let e = lock.packages[name], case .git(let url, nil) = e.location, let current = e.version,
                  let rs = ranges[name], !rs.isEmpty else { continue }
            progress("checking \(name)")
            let versions = try fetcher.gitVersions(url)
            if let best = versions.last(where: { v in rs.allSatisfy { $0.contains(v.version) } })?.version, best > current {
                out[name] = best
            }
        }
        return out
    }
}
