import Foundation

extension CompiledUnit {
    /// True if the statement is a class definition or extension.
    func isDefinition(_ code: DoItCode) -> Bool { code.statements.count == 1 && code.statements[0] is ClassDefNode }
    var definitions: [ClassDefNode] { statements.compactMap { isDefinition($0) ? ($0.statements[0] as! ClassDefNode) : nil } }
    /// Number of top-level statements that are not class definitions.
    public var plainStatementCount: Int { statements.filter { !isDefinition($0) }.count }
    /// Classes this unit needs that it does not define itself (superclasses and extended classes).
    func requiredClasses() -> [(name: String, line: Int)] {
        var defined = Set<String>()
        var out: [(String, Int)] = []
        for d in definitions {
            var need: [(String, Int)] = []
            switch d.kind {
            case .subclass(let s, let pos): need.append((s, pos))
            case .extend, .classExtend: need.append((d.name, d.namePos))
            }
            for (n, pos) in need where !defined.contains(n) { out.append((n, source.lineColumn(pos).line)) }
            if case .subclass = d.kind { defined.insert(d.name) }
        }
        return out
    }
}

extension STInterpreter {
    static var stampCounter = 0

    func absolutePath(_ path: String) -> String {
        let p = (path as NSString).expandingTildeInPath
        return p.hasPrefix("/") ? p : (currentDirectory as NSString).appendingPathComponent(p)
    }

    /// Reads and compiles a `.st` file (syntax errors carry the file name, line and column).
    public func compileFile(_ path: String) throws -> CompiledUnit {
        let full = absolutePath(path)
        guard let text = try? String(contentsOfFile: full, encoding: .utf8) else {
            throw makeError(STRuntimeError.self, "cannot read file '\(full)'")
        }
        return try compile(text, name: (full as NSString).lastPathComponent, path: full)
    }

    /// Runs the statements of a compiled file. `definitionsOnly` skips plain top-level statements (live reload).
    @discardableResult
    public func runFile(_ unit: CompiledUnit, definitionsOnly: Bool = false) throws -> AnyObject? {
        let savedFile = currentFile, savedDir = currentDirectory
        if let p = unit.source.path { currentFile = p; currentDirectory = (p as NSString).deletingLastPathComponent }
        let savedStamp = loadStamp
        defer { currentFile = savedFile; currentDirectory = savedDir; loadStamp = savedStamp }
        STInterpreter.stampCounter += 1
        loadStamp = STInterpreter.stampCounter
        if let p = unit.source.path, let pkg = packageOwning(file: p) { try checkPackageReplacements(unit, package: pkg) }
        var last: AnyObject? = nil
        for s in unit.statements where !definitionsOnly || unit.isDefinition(s) { last = try run(s) }
        if let p = unit.source.path { removeStaleExtensions(file: p) }
        return last
    }

    /// `sys fileIn:` / `stalk file.st`: class definitions and statements, in order. Answers the last value.
    @discardableResult
    public func fileIn(_ path: String) throws -> AnyObject? {
        let unit = try compileFile(path)
        guard let p = unit.source.path, !loadGroups.isEmpty, let g = loadGroup(containing: resolvedPath(p)) else { return try runFile(unit) }
        return try runGroupMember(unit, file: resolvedPath(p), in: g, definitionsOnly: false)
    }

    /// Runs a file of a load group after the run-time collision check, then records what it defines.
    func runGroupMember(_ unit: CompiledUnit, file: String, in g: STLoadGroup, definitionsOnly: Bool) throws -> AnyObject? {
        try checkGroupReload(unit, file: file, in: g)
        do {
            let v = try runFile(unit, definitionsOnly: definitionsOnly)
            recordGroupLoad(unit, file: file, in: g, succeeded: true)
            return v
        } catch {
            recordGroupLoad(unit, file: file, in: g, succeeded: false)
            throw error
        }
    }

    /// The `.st` files of a project folder: the application's (top-level `main.st` last), then those of the packages
    /// in `Packages/` (see `STProjectLayout`).
    public static func sourceFiles(in dir: String) -> [String] { STProjectLayout.allFiles(root: dir) }

    /// Orders compiled files so that a file is loaded after the files defining the classes it needs.
    /// `main.st` stays last (`mainLast`). Throws a clear error naming the missing classes when no order exists.
    func loadOrder(_ units: [CompiledUnit], mainLast: Bool = true) throws -> [CompiledUnit] {
        var pending = units
        var known = Set<String>()
        var order: [CompiledUnit] = []
        func available(_ n: String) -> Bool { known.contains(n) || globals[n]?.value.map { object_isClass($0) } == true || NSClassFromString(n) != nil }
        while !pending.isEmpty {
            var progressed = false
            var i = 0
            while i < pending.count {
                let u = pending[i]
                let isMain = mainLast && (u.source.path as NSString?)?.lastPathComponent == "main.st" && pending.count > 1
                if !isMain && u.requiredClasses().allSatisfy({ available($0.name) }) {
                    for d in u.definitions { if case .subclass = d.kind { known.insert(d.name) } }
                    order.append(u); pending.remove(at: i); progressed = true
                } else { i += 1 }
            }
            if !progressed {
                if pending.count == 1 { order.append(pending[0]); break }  // main.st (or a single file) reports its own error
                let missing = pending.flatMap { u in u.requiredClasses().filter { !available($0.name) }.map { "\($0.name) (needed by \(u.source.name):\($0.line))" } }
                throw makeError(STRuntimeError.self, "cannot load \(pending.map { $0.source.name }.joined(separator: ", ")): undefined classes \(missing.joined(separator: ", "))")
            }
        }
        return order
    }

    /// `sys fileInDirectory:` / `stalk <dir>`: loads the packages in `Packages/` (definitions only, dependency order),
    /// then every other `.st` file (see `STProjectLayout` and `loadOrder`). A package problem (missing dependency,
    /// cycle, unreadable `stalk.json`) stops the load before anything runs. Files that define the same name as another
    /// file of the folder are not run; the others are, then one error listing every collision is thrown.
    @discardableResult
    public func fileInDirectory(_ dir: String) throws -> AnyObject? {
        let full = absolutePath(dir)
        let plan = ProjectLoadPlan(root: full)
        if !plan.problems.isEmpty { throw makeError(STRuntimeError.self, plan.problems.map { $0.message }.joined(separator: "\n")) }
        plan.warnings.forEach(warningHandler)
        let units = try plan.allFiles.map { try compileFile($0) }
        let group = beginLoadGroup(root: full)
        let (runnable, collisions) = checkGroupLoad(units, in: group)
        // An error in a file that did run is reported after the collisions (they are the likely cause).
        func fail(_ e: STError) throws -> Never { throw collisions.isEmpty ? e : combinedCollisionError(collisions, then: e) }
        let appUnits = try runPackages(plan, units: runnable) { try fail($0) }
        let order: [CompiledUnit]
        do { order = try loadOrder(appUnits) } catch let e as STError { try fail(e) }
        var last: AnyObject? = nil
        for u in order {
            do { last = try runFile(u) } catch let e as STError { try fail(e) }
        }
        if !collisions.isEmpty { throw combinedCollisionError(collisions, then: nil) }
        return last
    }
}

extension STInterpreter {
    /// Absolute path relative to the interpreter's current directory (for tools).
    public func absolutePathForTools(_ path: String) -> String { absolutePath(path) }
}
