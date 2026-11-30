import Foundation

/// What a package defines, from its parsed files (nothing runs).
public struct STDefinitionSummary: Equatable {
    /// Classes it defines (`X subclass: Name`), sorted.
    public var classes: [String] = []
    /// Extended class (`NSString`, or `NSString class` for the class side) → selectors, sorted.
    public var extensions: [String: [String]] = [:]
    /// Defined class (`Name`, or `Name class`) → selectors of its body, sorted (to tell what an update drops).
    public var classMethods: [String: [String]] = [:]
    public init() {}
}

/// Result of `packagePreview`: the collisions of the would-be project and what each package defines.
public struct STPackagePreview {
    public var collisions: [STNameCollision] = []
    /// Package extension methods that would replace methods of Objective-C classes (the loader refuses them).
    public var cocoaReplacements: [STCocoaReplacement] = []
    public var summaries: [String: STDefinitionSummary] = [:]
    /// Classes defined by the application's files.
    public var applicationClasses: Set<String> = []
}

extension STInterpreter {
    /// Parses the project at `root` as if its `Packages/` folder were `packagesDirectory` (e.g. a staged copy) and
    /// answers the name collisions and Cocoa replacements (paths as they will be: `Packages/<name>/…`) and a summary per package.
    /// Nothing runs and no load group is recorded. Main thread only (it compiles). Throws on a file that does not compile.
    public func packagePreview(root: String, packagesDirectory: String) throws -> STPackagePreview {
        let full = resolvedPath(root)
        // Packages first, then the application: the order of a load (collisions name the earlier file first).
        var units: [CompiledUnit] = []
        var preview = STPackagePreview()
        let fm = FileManager.default
        for name in ((try? fm.contentsOfDirectory(atPath: packagesDirectory)) ?? []).sorted() where !name.hasPrefix(".") {
            let dir = (packagesDirectory as NSString).appendingPathComponent(name)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir, isDirectory: &isDir), isDir.boolValue else { continue }
            var summary = STDefinitionSummary()
            for f in STProjectLayout.collect(dir) {
                guard let text = try? String(contentsOfFile: f, encoding: .utf8) else { throw makeError(STRuntimeError.self, "cannot read file '\(f)'") }
                let rel = String(f.dropFirst(dir.count + 1))
                let shown = [full, STProjectLayout.packagesFolder, name, rel].joined(separator: "/")
                let u = try compile(text, name: (f as NSString).lastPathComponent, path: shown)
                units.append(u)
                preview.cocoaReplacements += cocoaReplacements(u, package: name)
                for d in u.definitions {
                    if d.isExtension {
                        for m in d.methods {
                            let key = d.name + (m.isClassSide ? " class" : "")
                            summary.extensions[key, default: []].append(m.selector)
                        }
                    } else {
                        summary.classes.append(d.name)
                        for m in d.methods { summary.classMethods[d.name + (m.isClassSide ? " class" : ""), default: []].append(m.selector) }
                    }
                }
            }
            summary.classes.sort()
            summary.extensions = summary.extensions.mapValues { Array(Set($0)).sorted() }
            summary.classMethods = summary.classMethods.mapValues { Array(Set($0)).sorted() }
            preview.summaries[name] = summary
        }
        for f in STProjectLayout.applicationFiles(root: full) {
            let u = try compileFile(f)
            units.append(u)
            for d in u.definitions where !d.isExtension { preview.applicationClasses.insert(d.name) }
        }
        preview.collisions = checkGroupLoad(units, in: STLoadGroup(root: full, interpreter: self)).errors
        return preview
    }
}
