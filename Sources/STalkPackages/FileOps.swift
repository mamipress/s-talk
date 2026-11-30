import Foundation
import STalkCore

/// File operations of the package manager (copying package contents with the package rules, paths).
enum FileOps {
    static let fm = FileManager.default

    /// Copies a package's contents from `src` to the new folder `dst`. Left out: dot files and folders, `__MACOSX`, and a
    /// `Packages/` folder at the top (dependencies are installed side by side). Refused: symbolic links and Swift
    /// files (packages hold `.st`, `.stui` and resources only; STAGE7-PACKAGES-DESIGN 2.6).
    static func copyPackage(name: String, from src: String, to dst: String) throws {
        try fm.createDirectory(atPath: dst, withIntermediateDirectories: true)
        guard let e = fm.enumerator(atPath: src) else { throw STPackageError("cannot read \(src)") }
        while let rel = e.nextObject() as? String {
            let last = (rel as NSString).lastPathComponent
            let type = e.fileAttributes?[.type] as? FileAttributeType
            if last.hasPrefix(".") || last == "__MACOSX" || (rel == STProjectLayout.packagesFolder && type == .typeDirectory) {
                if type == .typeDirectory { e.skipDescendants() }
                continue
            }
            let from = (src as NSString).appendingPathComponent(rel), to = (dst as NSString).appendingPathComponent(rel)
            switch type {
            case .typeDirectory?: try fm.createDirectory(atPath: to, withIntermediateDirectories: true)
            case .typeRegular?:
                if last.lowercased().hasSuffix(".swift") { throw STPackageError("package \(name) contains Swift code (\(rel)); packages may contain only .st, .stui and resource files") }
                try fm.copyItem(atPath: from, toPath: to)
            case .typeSymbolicLink?: throw STPackageError("package \(name) contains a symbolic link (\(rel)); packages may not contain symbolic links")
            default: throw STPackageError("package \(name) contains a special file (\(rel))")
            }
        }
    }

    /// Plain copy of a folder (an installed package kept as it is).
    static func copyTree(_ src: String, _ dst: String) throws {
        try fm.createDirectory(atPath: (dst as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try fm.copyItem(atPath: src, toPath: dst)
    }

    static func isDirectory(_ p: String) -> Bool {
        var d: ObjCBool = false
        return fm.fileExists(atPath: p, isDirectory: &d) && d.boolValue
    }

    static func standardized(_ p: String) -> String { (p as NSString).standardizingPath }

    /// Absolute path of `p` relative to `base`.
    static func absolute(_ p: String, base: String) -> String {
        let e = (p as NSString).expandingTildeInPath
        return standardized(e.hasPrefix("/") ? e : (base as NSString).appendingPathComponent(e))
    }

    /// `to` relative to `from` (both absolute), e.g. `../shared/Local`.
    static func relative(_ to: String, from: String) -> String {
        let a = standardized(from).split(separator: "/"), b = standardized(to).split(separator: "/")
        var i = 0
        while i < a.count, i < b.count, a[i] == b[i] { i += 1 }
        let parts = Array(repeating: "..", count: a.count - i) + b[i...].map(String.init)
        return parts.isEmpty ? "." : parts.joined(separator: "/")
    }

    /// A new empty directory.
    static func makeTemporaryDirectory(in parent: String, prefix: String) throws -> String {
        let d = (parent as NSString).appendingPathComponent("\(prefix)\(UUID().uuidString.prefix(8))")
        do { try fm.createDirectory(atPath: d, withIntermediateDirectories: true) } catch {
            throw STPackageError("cannot create \(d): \(error.localizedDescription)")
        }
        return d
    }

    /// rename(2): atomic, replaces an existing file (not a non-empty directory).
    static func rename(_ from: String, _ to: String) throws {
        if Foundation.rename(from, to) != 0 {
            throw STPackageError("cannot move \(from) to \(to): \(String(cString: strerror(errno)))")
        }
    }

    static func sha256Hex(_ s: String) -> String { STPackageHash.of(data: Data(s.utf8)) }
}
