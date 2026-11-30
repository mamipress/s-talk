import Foundation
import STalkCore
import STalkPackages

// Stage 7, step 2: fetching from local Git repositories (file://), ZIP files and folders. No network.

func runPackageFetchChecks() {
    runnerCheck("stage7 packages: git (file:// with tags) — add picks ^newest, lock has the commit, update follows a new tag, rev pins") {
        guard gitForTests != nil else { return (true, "SKIP: git is not available on this Mac") }
        var problems: [String] = []
        let repo = tempDir("pkg-git-repo"), p = tempDir("pkg-git-app")
        let ok = makeGitRepo(repo, [
            ("v1.0.0", ["stalk.json": packageManifest("PkGitKit", "1.0.0"), "Kit.st": "NSObject subclass: PkGitKit [ PkGitKit class >> v [ ^ '1.0.0' ] ]\n",
                        ".gitignore": "x\n"]),
            ("v1.1.0", ["stalk.json": packageManifest("PkGitKit", "1.1.0"), "Kit.st": "NSObject subclass: PkGitKit [ PkGitKit class >> v [ ^ '1.1.0' ] ]\n"]),
        ])
        guard ok else { return (false, "could not create the repository") }
        write(p, "main.st", "Transcript showCr: PkGitKit v.\n")
        let url = "file://" + repo
        let I = pkgQuietInterpreter()
        let m = testManager(p)
        let r = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: url)) }
        if let e = r.error { problems.append("add: \(e)") }
        let manifest = try STManifest.read(directory: p)
        if manifest?.dependencies["PkGitKit"] != .git(url: url, range: STVersionRange("^1.1.0")!) { problems.append("manifest \(manifest?.text ?? "nil")") }
        let entry = try STLockfile.read(directory: p)?.packages["PkGitKit"]
        let head = runTool(gitForTests!, ["-C", repo, "rev-parse", "v1.1.0"]).1.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry?.version != STSemVer(1, 1, 0) || entry?.commit != head { problems.append("lock entry \(String(describing: entry)) head \(head)") }
        let fm = FileManager.default
        if fm.fileExists(atPath: p + "/Packages/PkGitKit/.git") || fm.fileExists(atPath: p + "/Packages/PkGitKit/.gitignore") { problems.append("dot files copied") }
        if let e = entry, (try? STPackageHash.of(directory: p + "/Packages/PkGitKit")) != e.sha256 { problems.append("hash in the lock") }
        // A new tag inside the range: update takes it.
        write(repo, "Kit.st", "NSObject subclass: PkGitKit [ PkGitKit class >> v [ ^ '1.2.0' ] ]\n")
        write(repo, "stalk.json", packageManifest("PkGitKit", "1.2.0"))
        runTool(gitForTests!, ["-c", "user.email=t@e", "-c", "user.name=t", "commit", "-qam", "v1.2.0"], in: repo)
        runTool(gitForTests!, ["tag", "-a", "v1.2.0", "-m", "annotated"], in: repo)
        let m2 = testManager(p)   // fresh cache and tag list
        if let e = pkgRun(m2, I, { try m2.prepareInstall() }).error { problems.append("install: \(e)") }
        if try STLockfile.read(directory: p)?.packages["PkGitKit"]?.version != STSemVer(1, 1, 0) { problems.append("install moved the version") }
        let u = pkgRun(m2, I) { try m2.prepareUpdate([]) }
        if let e = u.error { problems.append("update: \(e)") }
        let newHead = runTool(gitForTests!, ["-C", repo, "rev-parse", "v1.2.0^{commit}"]).1.trimmingCharacters(in: .whitespacesAndNewlines)
        let e2 = try STLockfile.read(directory: p)?.packages["PkGitKit"]
        if e2?.version != STSemVer(1, 2, 0) || e2?.commit != newHead { problems.append("after update \(String(describing: e2))") }
        // Missing Packages/ is restored from the lock's commit by install (fresh cache: really fetched).
        try fm.removeItem(atPath: p + "/Packages")
        let m3 = testManager(p)
        if let e = pkgRun(m3, I, { try m3.prepareInstall() }).error { problems.append("reinstall: \(e)") }
        if readText(p, "Packages/PkGitKit/Kit.st")?.contains("1.2.0") != true { problems.append("not restored") }
        // A rev dependency (the first tag's commit).
        let p2 = tempDir("pkg-git-rev")
        write(p2, "main.st", "3\n")
        let m4 = testManager(p2)
        if let e = pkgRun(m4, I, { try m4.prepareAdd(STAddRequest(location: url, rev: "v1.0.0")) }).error { problems.append("rev: \(e)") }
        let e4 = try STLockfile.read(directory: p2)?.packages["PkGitKit"]
        let first = runTool(gitForTests!, ["-C", repo, "rev-parse", "v1.0.0"]).1.trimmingCharacters(in: .whitespacesAndNewlines)
        if e4?.commit != first || readText(p2, "Packages/PkGitKit/Kit.st")?.contains("1.0.0") != true { problems.append("rev entry \(String(describing: e4))") }
        if case .git(_, let rev)? = e4?.location, rev == "v1.0.0" {} else { problems.append("rev not recorded") }
        // No version satisfies the range.
        let p3 = tempDir("pkg-git-none")
        write(p3, "main.st", "3\n")
        let m5 = testManager(p3)
        let none = pkgRun(m5, I) { try m5.prepareAdd(STAddRequest(location: url, version: "^3.0.0")) }
        if none.error != "no version of \(url) satisfies ^3.0.0; available: 1.0.0, 1.1.0, 1.2.0" { problems.append("none: \(none.error ?? "no error")") }
        // Missing git: a clear message.
        let noGit = STPackageFetcher(cacheDirectory: tempDir("pkg-nogit-cache"), gitPath: nil)
        do { _ = try noGit.gitVersions(url); problems.append("no error without git") } catch {
            if !"\(error)".contains("xcode-select --install") { problems.append("missing git: \(error)") }
        }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: zip — a local archive with one top folder is unwrapped; unsafe archives are refused") {
        var problems: [String] = []
        let fm = FileManager.default
        let work = tempDir("pkg-zip")
        write(work, "src/PkZipKit-main/stalk.json", packageManifest("PkZipKit", "0.3.0"))
        write(work, "src/PkZipKit-main/Zip.st", "NSObject subclass: PkZipThing [ ]\n")
        let zip = work + "/PkZipKit.zip"
        runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", work + "/src/PkZipKit-main", zip])
        let p = tempDir("pkg-zip-app")
        write(p, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p)
        if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: zip)) }).error { problems.append("add: \(e)") }
        if !fm.fileExists(atPath: p + "/Packages/PkZipKit/Zip.st") { problems.append("not unwrapped: \((try? fm.subpathsOfDirectory(atPath: p + "/Packages")) ?? [])") }
        let e = try STLockfile.read(directory: p)?.packages["PkZipKit"]
        if e?.version != STSemVer(0, 3, 0) || e?.archiveSha256 != (try? STPackageHash.of(file: zip)) { problems.append("lock \(String(describing: e))") }
        if case .zip(let z)? = e?.location, z == "../stalk-test-pkg-zip-\(getpid())/PkZipKit.zip" {} else { problems.append("location \(String(describing: e?.location))") }
        // The archive changes behind the lock: install (missing folder) refuses, update accepts.
        try fm.removeItem(atPath: p + "/Packages")
        write(work, "src/PkZipKit-main/Zip.st", "NSObject subclass: PkZipThing [ | changed | ]\n")
        try fm.removeItem(atPath: zip)
        runTool("/usr/bin/ditto", ["-c", "-k", "--keepParent", work + "/src/PkZipKit-main", zip])
        let changed = pkgRun(m, I) { try m.prepareInstall() }
        if changed.error?.contains("changed since stalk.lock was written") != true { problems.append("changed archive: \(changed.error ?? "no error")") }
        if let e = pkgRun(m, I, { try m.prepareUpdate(["PkZipKit"]) }).error { problems.append("update: \(e)") }
        // Unsafe archives.
        let fetcher = STPackageFetcher(cacheDirectory: tempDir("pkg-zip-cache"), gitPath: nil)
        let cases: [(String, [(name: String, data: String, symlink: Bool)], String)] = [
            ("dotdot", [("pkg/../../evil.st", "x", false)], "leaves the destination folder"),
            ("absolute", [("/tmp/evil.st", "x", false)], "absolute or unusual path"),
            ("backslash", [("pkg\\..\\evil.st", "x", false)], "absolute or unusual path"),
            ("symlink", [("pkg/a.st", "x", false), ("pkg/link", "/etc/passwd", true)], "symbolic link"),
        ]
        for (name, entries, want) in cases {
            let z = work + "/\(name).zip"
            makeZip(z, entries)
            do { _ = try fetcher.fetchZip(z); problems.append("\(name): accepted") } catch {
                if !"\(error)".contains(want) { problems.append("\(name): \(error)") }
            }
        }
        if fm.fileExists(atPath: (NSTemporaryDirectory() as NSString).appendingPathComponent("evil.st")) { problems.append("evil.st was written") }
        // The hand-made writer itself produces archives ditto accepts.
        let good = work + "/good.zip"
        makeZip(good, [("PkZipGood/a.st", "NSObject subclass: PkZipGood [ ]\n", false)])
        do {
            let (dir, _) = try fetcher.fetchZip(good)
            if readText(dir, "a.st") == nil { problems.append("good archive: no a.st in \(dir)") }
        } catch { problems.append("good archive: \(error)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: path — copied without dot files and Packages/; Swift files and symbolic links are refused") {
        var problems: [String] = []
        let src = tempDir("pkg-path-src"), p = tempDir("pkg-path-app")
        write(src, "PkPathKit/stalk.json", packageManifest("PkPathKit", "2.0.0"))
        write(src, "PkPathKit/Kit.st", "NSObject subclass: PkPathThing [ ]\n")
        write(src, "PkPathKit/ui/Panel.stui", "{}\n")
        write(src, "PkPathKit/.hidden", "x")
        write(src, "PkPathKit/Packages/Other/o.st", "\"\"\n")
        write(p, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p)
        if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: src + "/PkPathKit")) }).error { problems.append("add: \(e)") }
        let files = ((try? FileManager.default.subpathsOfDirectory(atPath: p + "/Packages/PkPathKit")) ?? []).sorted()
        if files != ["Kit.st", "stalk.json", "ui", "ui/Panel.stui"] { problems.append("files \(files)") }
        write(src, "PkSwift/stalk.json", packageManifest("PkSwift", "1.0.0"))
        write(src, "PkSwift/Code.swift", "print(1)\n")
        let sw = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: src + "/PkSwift")) }
        if sw.error?.contains("contains Swift code (Code.swift)") != true { problems.append("swift: \(sw.error ?? "no error")") }
        write(src, "PkLink/a.st", "\"\"\n")
        try FileManager.default.createSymbolicLink(atPath: src + "/PkLink/link.st", withDestinationPath: "/etc/hosts")
        let ln = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: src + "/PkLink")) }
        if ln.error?.contains("contains a symbolic link (link.st)") != true { problems.append("symlink: \(ln.error ?? "no error")") }
        if FileManager.default.fileExists(atPath: p + "/Packages/PkSwift") || FileManager.default.fileExists(atPath: p + "/Packages/PkLink") { problems.append("refused package installed") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: cancellation stops an operation before anything is written") {
        let src = tempDir("pkg-cancel-src"), p = tempDir("pkg-cancel-app")
        write(src, "PkCancel/a.st", "NSObject subclass: PkCancelThing [ ]\n")
        write(p, "main.st", "3\n")
        let m = testManager(p)
        m.cancellation.cancel()
        let r = pkgRun(m, pkgQuietInterpreter()) { try m.prepareAdd(STAddRequest(location: src + "/PkCancel")) }
        let untouched = !FileManager.default.fileExists(atPath: p + "/Packages") && !FileManager.default.fileExists(atPath: p + "/stalk.json")
        return (r.error == "cancelled" && untouched, "error \(r.error ?? "none"), untouched \(untouched)")
    }
}
