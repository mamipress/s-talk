import Foundation
import STalkCore

/// A tagged version of a Git repository.
public struct STGitVersion: Equatable {
    public let version: STSemVer
    public let tag: String
    public let commit: String
    public init(version: STSemVer, tag: String, commit: String) { self.version = version; self.tag = tag; self.commit = commit }
}

/// Where the resolver gets versions and contents. `STPackageFetcher` is the real one; tests may substitute their own.
public protocol STPackageFetching: AnyObject {
    /// Version tags (`v1.2.0` / `1.2.0`) of a repository.
    func gitVersions(_ url: String) throws -> [STGitVersion]
    /// The contents of a repository at a tag, branch or commit (a folder without `.git`) and its commit.
    /// `expectedCommit`: the commit the ref is known to point to (a cached copy may be used).
    func fetchGit(_ url: String, ref: String, expectedCommit: String?) throws -> (directory: String, commit: String)
    /// The contents of a ZIP archive (URL or absolute local path), unwrapped, and the archive's SHA-256.
    func fetchZip(_ location: String) throws -> (directory: String, archiveSha256: String)
}

/// Fetches with `git` and `ditto` into a cache folder (default `~/Library/Caches/s-talk/packages`).
/// Nothing from a package is executed. Safe to use off the main thread.
public final class STPackageFetcher: STPackageFetching {
    public let cacheDirectory: String
    public let cancellation: STPackageCancellation
    /// nil: `git` was not found (git sources fail with a clear message).
    public let gitPath: String?
    public var progress: (String) -> Void = { _ in }
    private var versionMemo: [String: [STGitVersion]] = [:]

    public static var defaultCacheDirectory: String {
        if let env = ProcessInfo.processInfo.environment["STALK_PACKAGE_CACHE"], !env.isEmpty { return env }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.path ?? NSTemporaryDirectory()
        return (caches as NSString).appendingPathComponent("s-talk/packages")
    }

    public init(cacheDirectory: String = STPackageFetcher.defaultCacheDirectory, gitPath: String? = GitLocator.find(),
                cancellation: STPackageCancellation = STPackageCancellation()) {
        self.cacheDirectory = cacheDirectory
        self.gitPath = gitPath
        self.cancellation = cancellation
    }

    private var tools: ToolRunner { ToolRunner(cancellation: cancellation) }

    private func git() throws -> String {
        guard let g = gitPath else { throw STPackageError(GitLocator.missingMessage) }
        return g
    }

    private func checkURL(_ url: String) throws {
        if url.hasPrefix("-") || url.contains("\n") || url.contains("::") { throw STPackageError("not a repository URL: \(url)") }
    }

    // MARK: git

    public func gitVersions(_ url: String) throws -> [STGitVersion] {
        if let v = versionMemo[url] { return v }
        try checkURL(url)
        progress("listing versions of \(url)")
        let r = try tools.run(try git(), ["ls-remote", "--tags", url])
        var direct: [String: String] = [:], peeled: [String: String] = [:]
        for line in r.output.split(separator: "\n") {
            let parts = line.split(separator: "\t")
            guard parts.count == 2, parts[1].hasPrefix("refs/tags/") else { continue }
            var tag = String(parts[1].dropFirst("refs/tags/".count))
            if tag.hasSuffix("^{}") { tag.removeLast(3); peeled[tag] = String(parts[0]) } else { direct[tag] = String(parts[0]) }
        }
        var byVersion: [STSemVer: STGitVersion] = [:]
        for (tag, sha) in direct {
            guard let v = STSemVer(tag, allowV: true) else { continue }
            let g = STGitVersion(version: v, tag: tag, commit: peeled[tag] ?? sha)
            // `v1.2.0` and `1.2.0` both present: prefer the `v` tag.
            if let old = byVersion[v], old.tag.hasPrefix("v") { continue }
            byVersion[v] = g
        }
        let out = byVersion.values.sorted { $0.version < $1.version }
        versionMemo[url] = out
        return out
    }

    public func fetchGit(_ url: String, ref: String, expectedCommit: String?) throws -> (directory: String, commit: String) {
        try checkURL(url)
        if ref.hasPrefix("-") { throw STPackageError("not a revision: \(ref)") }
        let base = (cacheDirectory as NSString).appendingPathComponent("git/" + String(FileOps.sha256Hex(url).prefix(16)))
        // A known commit (or a ref that is a full commit id) can be taken from the cache before anything is fetched.
        let isCommit = ref.count == 40 && ref.allSatisfy { $0.isHexDigit }
        if let c = expectedCommit ?? (isCommit ? ref.lowercased() : nil), FileOps.isDirectory((base as NSString).appendingPathComponent(c)) {
            return ((base as NSString).appendingPathComponent(c), c)
        }
        let g = try git()
        progress("fetching \(url) \(ref)")
        let work = try FileOps.makeTemporaryDirectory(in: (cacheDirectory as NSString).appendingPathComponent("tmp"), prefix: "git-")
        defer { try? FileManager.default.removeItem(atPath: work) }
        let repo = (work as NSString).appendingPathComponent("repo")
        let safe = ["-c", "core.hooksPath=/dev/null", "-c", "advice.detachedHead=false", "-c", "core.symlinks=true"]
        try tools.run(g, ["init", "-q", repo])
        // A shallow fetch of the ref; servers that refuse an unadvertised commit get a full fetch instead.
        let shallow = try tools.run(g, safe + ["-C", repo, "fetch", "-q", "--depth", "1", url, ref], check: false)
        if shallow.status != 0 {
            try tools.run(g, safe + ["-C", repo, "fetch", "-q", url, "+refs/heads/*:refs/remotes/origin/*", "+refs/tags/*:refs/tags/*"])
            try tools.run(g, safe + ["-C", repo, "checkout", "-q", ref])
        } else {
            try tools.run(g, safe + ["-C", repo, "checkout", "-q", "FETCH_HEAD"])
        }
        let commit = try tools.run(g, ["-C", repo, "rev-parse", "HEAD"]).output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard commit.count == 40 else { throw STPackageError("git rev-parse gave no commit for \(url) \(ref)") }
        let final = (base as NSString).appendingPathComponent(commit)
        if FileOps.isDirectory(final) { return (final, commit) }
        try? FileManager.default.removeItem(atPath: (repo as NSString).appendingPathComponent(".git"))
        try FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        try FileOps.rename(repo, final)
        return (final, commit)
    }

    // MARK: zip

    public func fetchZip(_ location: String) throws -> (directory: String, archiveSha256: String) {
        let work = try FileOps.makeTemporaryDirectory(in: (cacheDirectory as NSString).appendingPathComponent("tmp"), prefix: "zip-")
        defer { try? FileManager.default.removeItem(atPath: work) }
        let archive: String
        if location.hasPrefix("http://") || location.hasPrefix("https://") {
            progress("downloading \(location)")
            archive = (work as NSString).appendingPathComponent("download.zip")
            try download(location, to: archive)
        } else {
            archive = location
            guard FileManager.default.fileExists(atPath: archive) else { throw STPackageError("ZIP file not found: \(location)") }
        }
        let sha = try STPackageHash.of(file: archive)
        let final = (cacheDirectory as NSString).appendingPathComponent("zip/\(sha)")
        if FileOps.isDirectory(final) { return (final, sha) }
        progress("unpacking \((location as NSString).lastPathComponent)")
        let dest = (work as NSString).appendingPathComponent("x")
        try ZipSafety.extract(archive, to: dest, tools: tools)
        let root = ZipSafety.unwrapped(dest)
        try FileManager.default.createDirectory(atPath: (final as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try FileOps.rename(root, final)
        return (final, sha)
    }

    private func download(_ url: String, to path: String) throws {
        guard let u = URL(string: url) else { throw STPackageError("not a URL: \(url)") }
        let sem = DispatchSemaphore(value: 0)
        var failure: Error?
        var status = 0
        let task = URLSession.shared.downloadTask(with: u) { tmp, response, error in
            failure = error
            status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if let t = tmp, error == nil { do { try FileManager.default.moveItem(at: t, to: URL(fileURLWithPath: path)) } catch { failure = error } }
            sem.signal()
        }
        task.resume()
        while sem.wait(timeout: .now() + 0.2) == .timedOut {
            if cancellation.isCancelled { task.cancel() }
        }
        try cancellation.check()
        if let e = failure { throw STPackageError("downloading \(url) failed: \(e.localizedDescription)") }
        if status != 0 && status != 200 { throw STPackageError("downloading \(url) failed: HTTP \(status)") }
    }
}
