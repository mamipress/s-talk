import Foundation

/// A name a file defines (STAGE7-PACKAGES-DESIGN 8.2): a class, or a method of a class (side, selector).
struct DefinedName: Hashable {
    let className: String
    /// nil: the class itself.
    let selector: String?
    let classSide: Bool
    var display: String { selector.map { "\(className)\(classSide ? " class" : "")>>\($0)" } ?? className }
}

/// Where a file defines a name.
struct NameClaim {
    let file: String
    let line: Int, column: Int
    /// A method of a class body (not of an `extend` block).
    let inClassBody: Bool
}

/// A load group: a project root or a `fileInDirectory:` folder. Records what each of its files defined when it
/// was last loaded; a collision is the same name defined by two different files of one group (design 8.1).
public final class STLoadGroup {
    public let root: String
    /// Resolved file path → names it defines.
    var claims: [String: [DefinedName: NameClaim]] = [:]
    weak var interpreter: STInterpreter?
    init(root: String, interpreter: STInterpreter) { self.root = root; self.interpreter = interpreter }

    /// Forgets the group (its project went away), unless another group has replaced it since.
    func drop() {
        if let I = interpreter, I.loadGroups[root] === self { I.loadGroups[root] = nil }
    }

    func relative(_ path: String) -> String {
        path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }
    func contains(_ path: String) -> Bool { path.hasPrefix(root + "/") }
}

extension CompiledUnit {
    /// The names this unit defines, at their first occurrence (class name / method selector).
    func definedNames(file: String) -> [DefinedName: NameClaim] {
        var out: [DefinedName: NameClaim] = [:]
        func add(_ n: DefinedName, _ pos: Int, body: Bool) {
            guard out[n] == nil else { return }
            let (l, c) = source.lineColumn(pos)
            out[n] = NameClaim(file: file, line: l, column: c, inClassBody: body)
        }
        for d in definitions {
            let body = !d.isExtension
            if body { add(DefinedName(className: d.name, selector: nil, classSide: false), d.namePos, body: false) }
            for m in d.methods { add(DefinedName(className: d.name, selector: m.selector, classSide: m.isClassSide), m.selectorStart, body: body) }
        }
        return out
    }
}

/// One clash: `second` is the later file (load) or the file being loaded (reload).
struct NameCollision {
    let name: DefinedName
    let first: NameClaim
    let second: NameClaim
}

extension STInterpreter {
    func resolvedPath(_ p: String) -> String { (absolutePath(p) as NSString).resolvingSymlinksInPath }

    /// Starts (or restarts) the record of a group; replaces an earlier group with the same root.
    func beginLoadGroup(root: String) -> STLoadGroup {
        let g = STLoadGroup(root: resolvedPath(root), interpreter: self)
        loadGroups[g.root] = g
        return g
    }

    /// The innermost group whose root contains the file (resolved path), if any.
    func loadGroup(containing file: String) -> STLoadGroup? {
        guard !loadGroups.isEmpty else { return nil }
        return loadGroups.values.filter { $0.contains(file) }.max { $0.root.count < $1.root.count }
    }

    /// Load-time check (B): records what every unit defines, and answers the units that may run plus one error
    /// per collision. Files involved in a collision are left out on both sides.
    func checkGroupLoad(_ units: [CompiledUnit], in group: STLoadGroup) -> (runnable: [CompiledUnit], errors: [STNameCollision]) {
        group.claims = [:]
        var order: [String] = []
        var byName: [DefinedName: [NameClaim]] = [:]
        for u in units {
            guard let p = u.source.path else { continue }
            let file = resolvedPath(p)
            let names = u.definedNames(file: file)
            group.claims[file] = names
            order.append(file)
            for (n, c) in names { byName[n, default: []].append(c) }
        }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [NameCollision] = []
        for (n, claims) in byName where claims.count > 1 {
            let sorted = claims.sorted { rank[$0.file]! < rank[$1.file]! }
            let first = sorted[0]
            for c in sorted.dropFirst() where !(first.inClassBody && c.inClassBody) {
                // Two class bodies with the same method also define the same class: that collision is reported.
                found.append(NameCollision(name: n, first: first, second: c))
            }
        }
        found.sort { (rank[$0.second.file]!, $0.second.line, $0.second.column, $0.name.display) < (rank[$1.second.file]!, $1.second.line, $1.second.column, $1.name.display) }
        let excluded = Set(found.flatMap { [$0.first.file, $0.second.file] })
        let runnable = units.filter { u in u.source.path.map { !excluded.contains(resolvedPath($0)) } ?? true }
        return (runnable, found.map { collisionError($0, group, reload: false) })
    }

    /// Run-time check (C): before a file of a group is (re)loaded, throws if another file of the group currently
    /// defines one of its names. Nothing is recorded or applied in that case.
    func checkGroupReload(_ unit: CompiledUnit, file: String, in group: STLoadGroup) throws {
        let names = unit.definedNames(file: file)
        var found: [NameCollision] = []
        // A deleted (or renamed) file no longer claims anything.
        for other in group.claims.keys where other != file && !FileManager.default.fileExists(atPath: other) { group.claims[other] = nil }
        for (other, claims) in group.claims where other != file {
            for (n, mine) in names {
                guard let theirs = claims[n], !(theirs.inClassBody && mine.inClassBody) else { continue }
                found.append(NameCollision(name: n, first: theirs, second: mine))
            }
        }
        guard !found.isEmpty else { return }
        found.sort { ($0.second.line, $0.second.column, $0.name.display) < ($1.second.line, $1.second.column, $1.name.display) }
        let errors = found.map { collisionError($0, group, reload: true) }
        let e = errors[0]
        if errors.count > 1 {
            e.others = Array(errors.dropFirst())
            e.messageText = errors.map { $0.messageText ?? "" }.joined(separator: "\n")
        }
        throw e
    }

    /// Records what a file defines after it was loaded. A failed load keeps the earlier claims as well
    /// (part of the file may have been applied).
    func recordGroupLoad(_ unit: CompiledUnit, file: String, in group: STLoadGroup, succeeded: Bool) {
        let names = unit.definedNames(file: file)
        if succeeded { group.claims[file] = names } else { group.claims[file, default: [:]].merge(names) { old, _ in old } }
    }

    private func collisionError(_ c: NameCollision, _ g: STLoadGroup, reload: Bool) -> STNameCollision {
        let e = STNameCollision()
        let a = g.relative(c.first.file), b = g.relative(c.second.file)
        e.name = c.name.display
        e.messageText = "\(e.name) is defined in both \(a):\(c.first.line) and \(b):\(c.second.line)"
            + (reload ? "; remove it from \(a) and save \(a) first" : "")
        e.file = c.second.file; e.line = c.second.line; e.column = c.second.column
        e.firstFile = c.first.file; e.firstLine = c.first.line; e.firstColumn = c.first.column
        return e
    }

    /// Collisions among the `.st` files of a folder, without running anything or recording a group
    /// (tools; `stalk pkg check` later). Throws on a file that does not compile.
    public func nameCollisions(inDirectory dir: String) throws -> [STNameCollision] {
        let full = absolutePath(dir)
        let units = try ProjectLoadPlan(root: full).allFiles.map { try compileFile($0) }
        return checkGroupLoad(units, in: STLoadGroup(root: resolvedPath(full), interpreter: self)).errors
    }

    /// One error for all collisions of a `fileInDirectory:` (thrown so that `stalk <dir>` fails), followed by the
    /// error that stopped the other files, if any (its backtrace is kept).
    func combinedCollisionError(_ errors: [STNameCollision], then extra: STError?) -> STNameCollision {
        let e = errors[0]
        e.others = Array(errors.dropFirst())
        let lines = errors.map { $0.messageText ?? "" } + (extra.map { [$0.fullDescription] } ?? [])
        e.messageText = lines.joined(separator: "\n")
        if let x = extra { e.backtrace = x.backtrace }
        return e
    }
}
