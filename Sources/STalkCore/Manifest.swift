import Foundation

/// A problem with a package file, a package operation or a package folder. `description` is the message for users.
public struct STPackageError: Error, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    /// `file: key: message` (the key is a dotted path such as `dependencies.DateKit.version`).
    public init(file: String, key: String?, _ message: String) {
        self.message = key.map { "\(file): \($0): \(message)" } ?? "\(file): \(message)"
    }
    public var description: String { message }
}

/// Where a dependency comes from (STAGE7-PACKAGES-DESIGN 4.1, 8.4).
public enum STDependencySource: Equatable, CustomStringConvertible {
    /// A Git repository; the version is chosen among its tags by the range.
    case git(url: String, range: STVersionRange)
    /// A Git repository at a fixed commit, tag or branch.
    case gitRev(url: String, rev: String)
    /// A ZIP archive (URL or local file).
    case zip(String)
    /// A local folder.
    case path(String)

    public var description: String {
        switch self {
        case .git(let u, let r): return "git \(u) \(r.text)"
        case .gitRev(let u, let r): return "git \(u) rev \(r)"
        case .zip(let z): return "zip \(z)"
        case .path(let p): return "path \(p)"
        }
    }

    /// The location without the version request: two requests for one package must agree on it.
    public var location: String {
        switch self {
        case .git(let u, _), .gitRev(let u, _): return "git \(u)"
        case .zip(let z): return "zip \(z)"
        case .path(let p): return "path \(p)"
        }
    }

    var json: JSONValue {
        switch self {
        case .git(let u, let r): return .object(["git": .string(u), "version": .string(r.text)])
        case .gitRev(let u, let r): return .object(["git": .string(u), "rev": .string(r)])
        case .zip(let z): return .object(["zip": .string(z)])
        case .path(let p): return .object(["path": .string(p)])
        }
    }

    static func parse(_ v: JSONValue, file: String, key: String) throws -> STDependencySource {
        guard let o = v.object else { throw STPackageError(file: file, key: key, "must be an object such as {\"git\": URL, \"version\": \"^1.0.0\"}") }
        for k in o.keys.sorted() where !["git", "version", "rev", "zip", "path"].contains(k) {
            throw STPackageError(file: file, key: "\(key).\(k)", "unknown key (use git with version or rev, zip, or path)")
        }
        func str(_ k: String) throws -> String? {
            guard let x = o[k] else { return nil }
            guard let s = x.string, !s.isEmpty else { throw STPackageError(file: file, key: "\(key).\(k)", "must be a non-empty string") }
            return s
        }
        let kinds = ["git", "zip", "path"].filter { o[$0] != nil }
        guard kinds.count == 1 else { throw STPackageError(file: file, key: key, "needs exactly one of \"git\", \"zip\" or \"path\"") }
        if let url = try str("git") {
            let version = try str("version"), rev = try str("rev")
            switch (version, rev) {
            case (let v?, nil):
                guard let r = STVersionRange(v) else { throw STPackageError(file: file, key: "\(key).version", "'\(v)' is not a version range (^1.2.0, ~1.2.0, >=1.0 or 1.2.3)") }
                return .git(url: url, range: r)
            case (nil, let r?): return .gitRev(url: url, rev: r)
            default: throw STPackageError(file: file, key: key, "a git dependency needs exactly one of \"version\" or \"rev\"")
            }
        }
        if o["version"] != nil || o["rev"] != nil {
            throw STPackageError(file: file, key: key, "\"version\" and \"rev\" are only for git dependencies")
        }
        if let z = try str("zip") { return .zip(z) }
        return .path(try str("path")!)
    }
}

/// Valid package name: starts with a letter or digit; letters, digits, `-` and `_`.
public func stIsValidPackageName(_ s: String) -> Bool {
    guard let f = s.unicodeScalars.first, f.isASCIIAlphanumeric else { return false }
    return s.unicodeScalars.allSatisfy { $0.isASCIIAlphanumeric || $0 == "-" || $0 == "_" }
}

extension Unicode.Scalar {
    var isASCIIAlphanumeric: Bool { isASCII && (properties.isAlphabetic || ("0"..."9").contains(self)) }
}

/// `stalk.json` of an application or a package (STAGE7-PACKAGES-DESIGN 4.1). Keys this edition does not know
/// are kept as they are, so read → write is byte-identical for a file written by s-talk.
public struct STManifest: Equatable {
    public var name: String?
    public var version: STSemVer?
    public var description: String?
    public var license: String?
    public var prefix: [String]?
    /// Required s-talk versions.
    public var stalk: STVersionRange?
    public var dependencies: [String: STDependencySource] = [:]
    /// Unknown keys (kept, ignored).
    public var other: [String: JSONValue] = [:]

    public init(name: String? = nil) { self.name = name }

    public static let fileName = "stalk.json"

    /// Reads `<dir>/stalk.json`; nil when there is none. `display` names the file in messages.
    public static func read(directory dir: String, display: String? = nil) throws -> STManifest? {
        let path = (dir as NSString).appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { throw STPackageError(file: display ?? path, key: nil, "cannot read the file") }
        return try parse(text, file: display ?? path)
    }

    public static func parse(_ text: String, file: String = fileName) throws -> STManifest {
        let v: JSONValue
        do { v = try JSONParser.parse(text) } catch let e as JSONParseError { throw STPackageError(file: file, key: nil, e.description) }
        guard var o = v.object else { throw STPackageError(file: file, key: nil, "must contain a JSON object") }
        var m = STManifest()
        func str(_ k: String) throws -> String? {
            guard let x = o.removeValue(forKey: k) else { return nil }
            guard let s = x.string else { throw STPackageError(file: file, key: k, "must be a string") }
            return s
        }
        if let n = try str("name") {
            guard stIsValidPackageName(n) else { throw STPackageError(file: file, key: "name", "'\(n)' is not a valid name (letters, digits, '-' and '_'; starting with a letter or digit)") }
            m.name = n
        }
        if let s = try str("version") {
            guard let v = STSemVer(s) else { throw STPackageError(file: file, key: "version", "'\(s)' is not a version (major.minor.patch, e.g. 1.2.0)") }
            m.version = v
        }
        m.description = try str("description")
        m.license = try str("license")
        if let s = try str("stalk") {
            guard let r = STVersionRange(s) else { throw STPackageError(file: file, key: "stalk", "'\(s)' is not a version range (^1.2.0, ~1.2.0, >=1.0 or 1.2.3)") }
            m.stalk = r
        }
        if let p = o.removeValue(forKey: "prefix") {
            guard let a = p.strings else { throw STPackageError(file: file, key: "prefix", "must be an array of strings") }
            m.prefix = a
        }
        if let d = o.removeValue(forKey: "dependencies") {
            guard let deps = d.object else { throw STPackageError(file: file, key: "dependencies", "must be an object (name → source)") }
            for name in deps.keys.sorted() {
                guard stIsValidPackageName(name) else { throw STPackageError(file: file, key: "dependencies.\(name)", "not a valid package name") }
                m.dependencies[name] = try STDependencySource.parse(deps[name]!, file: file, key: "dependencies.\(name)")
            }
        }
        m.other = o
        return m
    }

    public var json: JSONValue {
        var o = other
        if let n = name { o["name"] = .string(n) }
        if let v = version { o["version"] = .string(v.description) }
        if let d = description { o["description"] = .string(d) }
        if let l = license { o["license"] = .string(l) }
        if let s = stalk { o["stalk"] = .string(s.text) }
        if let p = prefix { o["prefix"] = .strings(p) }
        if !dependencies.isEmpty { o["dependencies"] = .object(dependencies.mapValues { $0.json }) }
        return .object(o)
    }

    /// Canonical text: sorted keys, two-space indentation, trailing newline (like `.stui`).
    public var text: String { JSONWriter.write(json) }

    public func write(directory dir: String) throws {
        try stWriteAtomically(text, to: (dir as NSString).appendingPathComponent(STManifest.fileName))
    }
}

/// One package of `stalk.lock` (STAGE7-PACKAGES-DESIGN 4.2, 8.4).
public struct STLockEntry: Equatable {
    /// Where it came from. For git with a range, the range is not recorded (the manifest has it).
    public var location: Location
    public var version: STSemVer?
    /// Git commit (git sources only).
    public var commit: String?
    /// Hash of the installed files (see `STPackageHash`).
    public var sha256: String
    /// Hash of the ZIP file itself (zip sources only).
    public var archiveSha256: String?

    public enum Location: Equatable {
        case git(String, rev: String?)
        case zip(String)
        case path(String)
    }

    public init(location: Location, version: STSemVer?, commit: String? = nil, sha256: String, archiveSha256: String? = nil) {
        self.location = location; self.version = version; self.commit = commit; self.sha256 = sha256; self.archiveSha256 = archiveSha256
    }

    /// True if this entry was made for the given manifest request (same location; same rev, or a version in range).
    public func matches(_ s: STDependencySource) -> Bool {
        switch (location, s) {
        case (.git(let u, nil), .git(let u2, let r)): return u == u2 && version.map { r.contains($0) } == true
        case (.git(let u, let rev?), .gitRev(let u2, let rev2)): return u == u2 && rev == rev2
        case (.zip(let a), .zip(let b)), (.path(let a), .path(let b)): return a == b
        default: return false
        }
    }

    public var sourceDescription: String {
        switch location {
        case .git(let u, let rev): return "git \(u)" + (rev.map { " rev \($0)" } ?? "")
        case .zip(let z): return "zip \(z)"
        case .path(let p): return "path \(p)"
        }
    }

    var json: JSONValue {
        var o: [String: JSONValue] = ["sha256": .string(sha256)]
        switch location {
        case .git(let u, let rev): o["git"] = .string(u); if let r = rev { o["rev"] = .string(r) }
        case .zip(let z): o["zip"] = .string(z)
        case .path(let p): o["path"] = .string(p)
        }
        if let v = version { o["version"] = .string(v.description) }
        if let c = commit { o["commit"] = .string(c) }
        if let a = archiveSha256 { o["archiveSha256"] = .string(a) }
        return .object(o)
    }

    static func parse(_ v: JSONValue, file: String, key: String) throws -> STLockEntry {
        guard let o = v.object else { throw STPackageError(file: file, key: key, "must be an object") }
        let known = ["git", "rev", "zip", "path", "version", "commit", "sha256", "archiveSha256"]
        for k in o.keys.sorted() where !known.contains(k) { throw STPackageError(file: file, key: "\(key).\(k)", "unknown key") }
        func str(_ k: String) throws -> String? {
            guard let x = o[k] else { return nil }
            guard let s = x.string, !s.isEmpty else { throw STPackageError(file: file, key: "\(key).\(k)", "must be a non-empty string") }
            return s
        }
        let kinds = ["git", "zip", "path"].filter { o[$0] != nil }
        guard kinds.count == 1 else { throw STPackageError(file: file, key: key, "needs exactly one of \"git\", \"zip\" or \"path\"") }
        let loc: Location
        if let g = try str("git") { loc = .git(g, rev: try str("rev")) }
        else if let z = try str("zip") { loc = .zip(z) }
        else { loc = .path(try str("path")!) }
        if case .git = loc {} else if o["rev"] != nil { throw STPackageError(file: file, key: "\(key).rev", "only for git packages") }
        var version: STSemVer? = nil
        if let s = try str("version") {
            guard let v = STSemVer(s) else { throw STPackageError(file: file, key: "\(key).version", "'\(s)' is not a version") }
            version = v
        }
        guard let sha = try str("sha256"), sha.count == 64, sha.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else {
            throw STPackageError(file: file, key: "\(key).sha256", "missing or not 64 lowercase hex digits")
        }
        return STLockEntry(location: loc, version: version, commit: try str("commit"), sha256: sha, archiveSha256: try str("archiveSha256"))
    }
}

/// `stalk.lock`: what was installed (STAGE7-PACKAGES-DESIGN 4.2).
public struct STLockfile: Equatable {
    public static let fileName = "stalk.lock"
    public static let formatVersion = 1
    public var packages: [String: STLockEntry] = [:]
    public init(packages: [String: STLockEntry] = [:]) { self.packages = packages }

    public static func read(directory dir: String, display: String? = nil) throws -> STLockfile? {
        let path = (dir as NSString).appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { throw STPackageError(file: display ?? path, key: nil, "cannot read the file") }
        return try parse(text, file: display ?? path)
    }

    public static func parse(_ text: String, file: String = fileName) throws -> STLockfile {
        let v: JSONValue
        do { v = try JSONParser.parse(text) } catch let e as JSONParseError { throw STPackageError(file: file, key: nil, e.description) }
        guard let o = v.object else { throw STPackageError(file: file, key: nil, "must contain a JSON object") }
        for k in o.keys.sorted() where !["packages", "version"].contains(k) { throw STPackageError(file: file, key: k, "unknown key") }
        guard let n = o["version"]?.number else { throw STPackageError(file: file, key: "version", "missing (the format version, 1)") }
        guard Int(exactly: n) == formatVersion else {
            throw STPackageError(file: file, key: "version", "format \(JSONWriter.number(n)) is not supported by this s-talk (it reads format \(formatVersion))")
        }
        var lock = STLockfile()
        if let p = o["packages"] {
            guard let pk = p.object else { throw STPackageError(file: file, key: "packages", "must be an object (name → package)") }
            for name in pk.keys.sorted() {
                guard stIsValidPackageName(name) else { throw STPackageError(file: file, key: "packages.\(name)", "not a valid package name") }
                lock.packages[name] = try STLockEntry.parse(pk[name]!, file: file, key: "packages.\(name)")
            }
        }
        return lock
    }

    public var json: JSONValue {
        .object(["packages": .object(packages.mapValues { $0.json }), "version": .number(Double(STLockfile.formatVersion))])
    }

    public var text: String { JSONWriter.write(json) }

    public func write(directory dir: String) throws {
        try stWriteAtomically(text, to: (dir as NSString).appendingPathComponent(STLockfile.fileName))
    }
}

/// Writes through a temporary file in the same folder and renames it over the destination.
public func stWriteAtomically(_ text: String, to path: String) throws {
    do { try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic) } catch {
        throw STPackageError("cannot write \(path): \(error.localizedDescription)")
    }
}
