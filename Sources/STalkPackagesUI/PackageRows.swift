import AppKit
import STalkCore
import STalkPackages

/// One row of the Packages window's table.
public struct PackageRow: Equatable {
    public enum State: Equatable { case ok, updateAvailable, modified, missing, notInLock, unused, collision }
    public let name: String
    public let version: String
    public let source: String
    public let state: State
    /// Named in the application's `stalk.json` (only those can be removed).
    public let isDirect: Bool
    public let newerVersion: String?

    public var status: String {
        switch state {
        case .ok: return "ok"
        case .updateAvailable: return "update available" + (newerVersion.map { " (\($0))" } ?? "")
        case .modified: return "modified locally"
        case .missing: return "missing"
        case .notInLock: return "not in stalk.lock"
        case .unused: return "not required"
        case .collision: return "collision"
        }
    }

    var statusColor: NSColor {
        switch state {
        case .ok: return .secondaryLabelColor
        case .updateAvailable, .modified, .unused: return .systemOrange
        case .missing, .notInLock, .collision: return .systemRed
        }
    }
}

/// What the Packages window knows about a project (read from disk; nothing is fetched).
struct PackageSnapshot {
    var rows: [PackageRow] = []
    var manifest: STManifest?
    var lock: STLockfile?
    var folders: [STPackageFolder] = []
    var summaries: [String: STDefinitionSummary] = [:]
    /// Problems that `Install` would fix (stalk.json / stalk.lock / Packages/ disagree).
    var problems: [String] = []
    var readError: String?

    @MainActor
    static func read(root: String, updates: [String: STSemVer], interpreter: STInterpreter) -> PackageSnapshot {
        var s = PackageSnapshot()
        do {
            s.manifest = try STManifest.read(directory: root, display: STManifest.fileName)
            s.lock = try STLockfile.read(directory: root, display: STLockfile.fileName)
        } catch { s.readError = "\(error)" }
        s.folders = STProjectLayout.packageFolders(root: root).0
        let statuses: [STPackageStatus]
        do { statuses = try STPackageCheck.statuses(root: root) } catch {
            s.readError = s.readError ?? "\(error)"
            statuses = []
        }
        s.problems = STPackageCheck.problems(root: root)
        // Packages with a file involved in a name collision.
        var collided = Set<String>()
        if let cs = try? interpreter.nameCollisions(inDirectory: root) {
            for c in cs.flatMap({ [$0] + $0.others }) {
                for f in [c.file ?? "", c.firstFile] {
                    if let n = STProjectLayout.packageName(ofFile: (f as NSString).resolvingSymlinksInPath, root: root) { collided.insert(n) }
                }
            }
        }
        let packages = (root as NSString).appendingPathComponent(STProjectLayout.packagesFolder)
        s.summaries = (try? interpreter.packagePreview(root: root, packagesDirectory: packages))?.summaries ?? [:]
        let direct = Set(s.manifest?.dependencies.keys.map { $0 } ?? [])
        for st in statuses {
            var state: PackageRow.State
            switch st.state {
            case .ok: state = .ok
            case .modified: state = .modified
            case .missing: state = .missing
            case .notInLock: state = .notInLock
            case .unused: state = .unused
            }
            let newer = updates[st.name].flatMap { n in st.entry?.version.map { n > $0 } == true ? n : nil }
            if state == .ok, newer != nil { state = .updateAvailable }
            if collided.contains(st.name) { state = .collision }
            let source = st.entry?.sourceDescription ?? s.manifest?.dependencies[st.name]?.description ?? "Packages/\(st.name)"
            s.rows.append(PackageRow(name: st.name, version: versionText(st.entry, st.folder), source: source, state: state,
                                     isDirect: direct.contains(st.name), newerVersion: newer.map { "\($0)" }))
        }
        for (name, src) in (s.manifest?.dependencies ?? [:]).sorted(by: { $0.key < $1.key }) where !s.rows.contains(where: { $0.name == name }) {
            s.rows.append(PackageRow(name: name, version: "—", source: src.description, state: .missing, isDirect: true, newerVersion: nil))
        }
        s.rows.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return s
    }

    static func versionText(_ e: STLockEntry?, _ f: STPackageFolder?) -> String {
        if let e {
            if case .git(_, let rev?) = e.location, let c = e.commit { return (e.version.map { "\($0) " } ?? "") + "@" + String(c.prefix(8)) + " (\(rev))" }
            if let v = e.version { return "\(v)" }
        }
        return f?.manifest?.version.map { "\($0)" } ?? "—"
    }
}
