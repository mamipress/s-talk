import Foundation

/// State of one package of a project, from `stalk.json`, `stalk.lock` and `Packages/` (nothing is fetched).
public struct STPackageStatus {
    public enum State: Equatable {
        case ok
        /// The installed files differ from the hash in the lock.
        case modified
        /// In the lock, but `Packages/<name>` is missing.
        case missing
        /// A folder in `Packages/` that the lock does not know.
        case notInLock
        /// In the lock, but neither the application nor another package requires it.
        case unused
    }
    public let name: String
    public let state: State
    public let entry: STLockEntry?
    public let folder: STPackageFolder?
}

/// Consistency of a project's packages without fetching (`stalk pkg check`, `stalk pkg list`, the packaging scripts).
public enum STPackageCheck {
    /// The state of every package named by the lock or present in `Packages/`, sorted by name.
    public static func statuses(root: String) throws -> [STPackageStatus] {
        let manifest = try STManifest.read(directory: root, display: STManifest.fileName)
        let lock = try STLockfile.read(directory: root, display: STLockfile.fileName)
        let (folders, readErrors) = STProjectLayout.packageFolders(root: root)
        if let e = readErrors.first { throw e }
        let byName = Dictionary(folders.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        // Required: the application's dependencies and, transitively, those of the installed packages.
        var required = Set<String>()
        var queue = manifest.map { Array($0.dependencies.keys) } ?? []
        while let n = queue.popLast() {
            guard required.insert(n).inserted else { continue }
            queue += byName[n]?.dependencies ?? []
        }
        var out: [STPackageStatus] = []
        let names = Set(folders.map { $0.name }).union(lock.map { Array($0.packages.keys) } ?? [])
        for n in names.sorted() {
            let entry = lock?.packages[n], folder = byName[n]
            let state: STPackageStatus.State
            if let e = entry {
                if let f = folder {
                    state = (try? STPackageHash.of(directory: f.path)) == e.sha256 ? (required.contains(n) || manifest == nil ? .ok : .unused) : .modified
                } else { state = .missing }
            } else { state = lock == nil ? .ok : .notInLock }
            out.append(STPackageStatus(name: n, state: state, entry: entry, folder: folder))
        }
        return out
    }

    /// Problems to fix before the project is shipped or committed; empty when all is consistent.
    /// A project without `stalk.json` and `stalk.lock` only has its `Packages/` dependencies checked.
    public static func problems(root: String) -> [String] {
        var out: [String] = []
        let manifest: STManifest?, lock: STLockfile?
        do {
            manifest = try STManifest.read(directory: root, display: STManifest.fileName)
            lock = try STLockfile.read(directory: root, display: STLockfile.fileName)
        } catch { return ["\(error)"] }
        let all: [STPackageStatus]
        do { all = try statuses(root: root) } catch { return ["\(error)"] }
        if let m = manifest, !m.dependencies.isEmpty, lock == nil {
            out.append("stalk.lock is missing; run `stalk pkg install`")
        }
        if let m = manifest, let l = lock {
            for (n, src) in m.dependencies.sorted(by: { $0.key < $1.key }) where !(l.packages[n]?.matches(src) ?? false) {
                out.append("stalk.lock does not match stalk.json for \(n) (\(src)); run `stalk pkg install`")
            }
        }
        for s in all {
            switch s.state {
            case .ok: break
            case .modified: out.append("Packages/\(s.name) differs from stalk.lock (modified locally); run `stalk pkg install --force` to restore it")
            case .missing: out.append("Packages/\(s.name) is missing; run `stalk pkg install`")
            case .notInLock: out.append("Packages/\(s.name) is not in stalk.lock; remove the folder, or add the package with `stalk pkg add`")
            case .unused: out.append("\(s.name) is in stalk.lock but nothing requires it; run `stalk pkg install`")
            }
        }
        let (folders, _) = STProjectLayout.packageFolders(root: root)
        // A dependency missing because a locked package is missing is already reported above.
        let missing = Set(all.filter { $0.state == .missing }.map { $0.name })
        out += STProjectLayout.ordered(folders, notInstalled: missing).errors.map { $0.message }
        return out
    }
}
