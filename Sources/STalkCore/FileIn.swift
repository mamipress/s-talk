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
        var last: AnyObject? = nil
        for s in unit.statements where !definitionsOnly || unit.isDefinition(s) { last = try run(s) }
        if let p = unit.source.path { removeStaleExtensions(file: p) }
        return last
    }

    /// `sys fileIn:` / `stalk file.st`: class definitions and statements, in order. Answers the last value.
    @discardableResult
    public func fileIn(_ path: String) throws -> AnyObject? {
        try runFile(try compileFile(path))
    }

    /// All `*.st` files below a directory (recursive, sorted by relative path), with a top-level `main.st` last.
    public static func sourceFiles(in dir: String) -> [String] {
        let fm = FileManager.default
        var out: [String] = []
        if let e = fm.enumerator(atPath: dir) {
            while let rel = e.nextObject() as? String {
                if rel.hasSuffix(".st"), !(rel as NSString).lastPathComponent.hasPrefix(".") { out.append(rel) }
            }
        }
        out.sort()
        if let i = out.firstIndex(of: "main.st") { out.append(out.remove(at: i)) }
        return out.map { (dir as NSString).appendingPathComponent($0) }
    }

    /// Orders compiled files so that a file is loaded after the files defining the classes it needs.
    /// `main.st` stays last. Throws a clear error naming the missing classes when no order exists.
    func loadOrder(_ units: [CompiledUnit]) throws -> [CompiledUnit] {
        var pending = units
        var known = Set<String>()
        var order: [CompiledUnit] = []
        func available(_ n: String) -> Bool { known.contains(n) || globals[n]?.value.map { object_isClass($0) } == true || NSClassFromString(n) != nil }
        while !pending.isEmpty {
            var progressed = false
            var i = 0
            while i < pending.count {
                let u = pending[i]
                let isMain = (u.source.path as NSString?)?.lastPathComponent == "main.st" && pending.count > 1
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

    /// `sys fileInDirectory:` / `stalk <dir>`: loads every `.st` file (see `sourceFiles(in:)` and `loadOrder`).
    @discardableResult
    public func fileInDirectory(_ dir: String) throws -> AnyObject? {
        let full = absolutePath(dir)
        let units = try STInterpreter.sourceFiles(in: full).map { try compileFile($0) }
        var last: AnyObject? = nil
        for u in try loadOrder(units) { last = try runFile(u) }
        return last
    }
}

extension STInterpreter {
    /// Absolute path relative to the interpreter's current directory (for tools).
    public func absolutePathForTools(_ path: String) -> String { absolutePath(path) }
}
