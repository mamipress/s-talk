import Foundation
import STalkCore
import STalkPackages

// Helpers of the package checks (PackageModelChecks.swift, PackageFetchChecks.swift, PackageLoadChecks.swift).

func pkgQuietInterpreter(transcript: UnsafeMutablePointer<String>? = nil, errors: UnsafeMutablePointer<[STError]>? = nil,
                         warnings: UnsafeMutablePointer<[String]>? = nil) -> STInterpreter {
    let I = STInterpreter()
    I.transcriptOutput = { s in transcript?.pointee += s }
    I.warningHandler = { w in warnings?.pointee.append(w) }
    I.errorHandler = { e in errors?.pointee.append(e) }
    return I
}

func readText(_ dir: String, _ file: String) -> String? {
    try? String(contentsOfFile: (dir as NSString).appendingPathComponent(file), encoding: .utf8)
}

/// Runs a tool; answers status and combined output.
@discardableResult
func runTool(_ tool: String, _ args: [String], in dir: String? = nil, env: [String: String] = [:]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    if let d = dir { p.currentDirectoryURL = URL(fileURLWithPath: d) }
    var e = ProcessInfo.processInfo.environment
    for (k, v) in env { e[k] = v }
    p.environment = e
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = pipe
    guard (try? p.run()) != nil else { return (-1, "cannot run \(tool)") }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

let gitForTests: String? = GitLocator.find()

/// A Git repository in `dir` with one commit (and tag) per version: `files` gives the files of each version.
func makeGitRepo(_ dir: String, _ versions: [(tag: String, files: [String: String])]) -> Bool {
    guard let git = gitForTests else { return false }
    try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    guard runTool(git, ["init", "-q", "-b", "main"], in: dir).0 == 0 else { return false }
    for v in versions {
        for (f, text) in v.files { write(dir, f, text) }
        runTool(git, ["add", "-A"], in: dir)
        runTool(git, ["-c", "user.email=test@example.com", "-c", "user.name=test", "commit", "-q", "-m", v.tag], in: dir)
        runTool(git, ["tag", v.tag], in: dir)
    }
    return true
}

func packageManifest(_ name: String, _ version: String, deps: String = "") -> String {
    "{\n" + (deps.isEmpty ? "" : "  \"dependencies\": {\(deps)},\n") + "  \"name\": \"\(name)\",\n  \"version\": \"\(version)\"\n}\n"
}

/// A package manager for a test project, with its own cache.
func testManager(_ root: String, fetcher: STPackageFetching? = nil) -> STPackageManager {
    STPackageManager(root: root, fetcher: fetcher, cacheDirectory: tempDir("pkgcache-\(UUID().uuidString.prefix(6))"))
}

/// prepare → plan → apply (or the error text).
@discardableResult
func pkgRun(_ m: STPackageManager, _ I: STInterpreter, apply: Bool = true, _ prepare: () throws -> STPreparedChange) -> (plan: STPackagePlan?, error: String?) {
    do {
        let prepared = try prepare()
        let plan = try m.plan(prepared, interpreter: I)
        if apply && plan.canApply { try m.apply(plan) } else { m.discard(prepared) }
        return (plan, nil)
    } catch {
        return (nil, "\(error)")
    }
}

/// Fetcher for resolution checks: repositories in memory (url → version → files), written to temp folders on fetch.
final class FakeFetcher: STPackageFetching {
    var repos: [String: [String: [String: String]]] = [:]
    var fetches: [String] = []
    let dir = tempDir("fakefetch-\(UUID().uuidString.prefix(6))")

    func commit(_ url: String, _ v: String) -> String { String(STPackageHash.of(data: Data((url + "@" + v).utf8)).prefix(40)) }

    func gitVersions(_ url: String) throws -> [STGitVersion] {
        guard let r = repos[url] else { throw STPackageError("no such repository \(url)") }
        return r.keys.compactMap { v in STSemVer(v).map { STGitVersion(version: $0, tag: "v" + v, commit: commit(url, v)) } }.sorted { $0.version < $1.version }
    }

    func fetchGit(_ url: String, ref: String, expectedCommit: String?) throws -> (directory: String, commit: String) {
        guard let r = repos[url] else { throw STPackageError("no such repository \(url)") }
        let v = r.keys.first { "refs/tags/v" + $0 == ref || commit(url, $0) == ref || $0 == ref }
        guard let version = v else { throw STPackageError("no ref \(ref) in \(url)") }
        fetches.append("\(url)@\(version)")
        let d = (dir as NSString).appendingPathComponent("\(UUID().uuidString)")
        for (f, text) in r[version]! { write(d, f, text) }
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return (d, commit(url, version))
    }

    func fetchZip(_ location: String) throws -> (directory: String, archiveSha256: String) { throw STPackageError("no zip in the fake fetcher") }

    /// A package version: stalk.json plus one .st file defining a class.
    func add(_ url: String, _ name: String, _ version: String, deps: String = "", st: String? = nil) {
        repos[url, default: [:]][version] = ["stalk.json": packageManifest(name, version, deps: deps),
                                             "\(name).st": st ?? "NSObject subclass: \(name)Thing [ v [ ^ '\(version)' ] ]\n"]
    }
}

/// A minimal ZIP writer (stored entries) for archive checks. `symlink` entries get the Unix symlink mode.
func makeZip(_ path: String, _ entries: [(name: String, data: String, symlink: Bool)]) {
    func crc32(_ d: [UInt8]) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for b in d {
            c ^= UInt32(b)
            for _ in 0..<8 { c = (c >> 1) ^ (0xEDB8_8320 & (0 &- (c & 1))) }
        }
        return ~c
    }
    var out: [UInt8] = [], central: [UInt8] = []
    func u16(_ v: Int, _ a: inout [UInt8]) { a += [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
    func u32(_ v: UInt32, _ a: inout [UInt8]) { u16(Int(v & 0xFFFF), &a); u16(Int(v >> 16), &a) }
    for e in entries {
        let name = Array(e.name.utf8), data = Array(e.data.utf8), crc = crc32(data), offset = out.count
        u32(0x0403_4b50, &out); u16(20, &out); u16(0, &out); u16(0, &out); u16(0, &out); u16(0, &out)
        u32(crc, &out); u32(UInt32(data.count), &out); u32(UInt32(data.count), &out); u16(name.count, &out); u16(0, &out)
        out += name + data
        u32(0x0201_4b50, &central); u16(0x0314, &central); u16(20, &central); u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
        u32(crc, &central); u32(UInt32(data.count), &central); u32(UInt32(data.count), &central); u16(name.count, &central)
        u16(0, &central); u16(0, &central); u16(0, &central); u16(0, &central)
        let mode: UInt32 = e.symlink ? 0o120777 : (e.name.hasSuffix("/") ? 0o040755 : 0o100644)
        u32(mode << 16, &central); u32(UInt32(offset), &central)
        central += name
    }
    let cdOffset = out.count
    out += central
    u32(0x0605_4b50, &out); u16(0, &out); u16(0, &out); u16(entries.count, &out); u16(entries.count, &out)
    u32(UInt32(central.count), &out); u32(UInt32(cdOffset), &out); u16(0, &out)
    FileManager.default.createFile(atPath: path, contents: Data(out))
}
