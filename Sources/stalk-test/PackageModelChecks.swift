import Foundation
import STalkCore
import STalkPackages

// Stage 7, step 2 (docs/STAGE7-PACKAGES-NOTES.md): versions, stalk.json / stalk.lock, hashing, resolution.

func runPackageModelChecks() {
    runnerCheck("stage7 packages: versions and ranges (^ ~ >= exact), s-talk's own version") {
        var problems: [String] = []
        func v(_ s: String) -> STSemVer { STSemVer(s)! }
        let cases: [(String, String, Bool)] = [
            ("^1.2.0", "1.2.0", true), ("^1.2.0", "1.9.9", true), ("^1.2.0", "2.0.0", false), ("^1.2.0", "1.1.9", false),
            ("^0.3.1", "0.3.5", true), ("^0.3.1", "0.4.0", false), ("^0.0.3", "0.0.4", false),
            ("~1.2.0", "1.2.9", true), ("~1.2.0", "1.3.0", false),
            (">=1.0", "1.0.0", true), (">=1.0", "7.0.0", true), (">=1.0", "0.9.9", false), (">=2", "2.0.0", true),
            ("1.2.3", "1.2.3", true), ("1.2.3", "1.2.4", false),
        ]
        for (r, x, want) in cases {
            guard let range = STVersionRange(r) else { problems.append("\(r) did not parse"); continue }
            if range.contains(v(x)) != want { problems.append("\(r) contains \(x): \(!want)") }
        }
        for bad in ["^1.2", "~1", "1.2", "01.2.3", "1.2.3-beta", ">1.0", "^", "", "1.2.3.4", "v1.2.3"] where STVersionRange(bad) != nil {
            problems.append("'\(bad)' parsed as a range")
        }
        if STSemVer("v1.4.2", allowV: true) != STSemVer(1, 4, 2) || STSemVer("v1.4.2") != nil { problems.append("v prefix") }
        if !(v("1.10.0") > v("1.9.3")) { problems.append("numeric order") }
        if STalkVersion.current.description != "0.5.0" || STalkVersion.banner != "s-talk 0.5.0" { problems.append("version \(STalkVersion.banner)") }
        if evalString(STInterpreter(), "sys version") != "'s-talk 0.5.0'" { problems.append("sys version") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: stalk.json and stalk.lock read → write byte-identical; unknown top-level keys kept") {
        var problems: [String] = []
        let manifest = """
        {
          "dependencies": {
            "DateKit": {
              "git": "https://github.com/example/stalk-datekit",
              "version": "^1.2.0"
            },
            "Local": {
              "path": "../shared/Local"
            },
            "Pinned": {
              "git": "file:///tmp/pinned",
              "rev": "main"
            },
            "Zipped": {
              "zip": "https://example.com/z.zip"
            }
          },
          "description": "連絡先を管理するアプリ \\"quoted\\"",
          "homepage": "https://example.com",
          "license": "MIT",
          "name": "Contacts",
          "prefix": ["CT", "CX"],
          "stalk": ">=0.5",
          "version": "1.0.0"
        }

        """
        let m = try STManifest.parse(manifest)
        if m.text != manifest { problems.append("manifest:\n\(m.text)") }
        if m.other["homepage"]?.string != "https://example.com" { problems.append("unknown key lost") }
        if m.dependencies["Pinned"] != .gitRev(url: "file:///tmp/pinned", rev: "main") { problems.append("rev") }
        let lock = """
        {
          "packages": {
            "DateKit": {
              "commit": "3f2a000000000000000000000000000000000000",
              "git": "https://github.com/example/stalk-datekit",
              "sha256": "9c1e000000000000000000000000000000000000000000000000000000000000",
              "version": "1.2.3"
            },
            "Zipped": {
              "archiveSha256": "aa",
              "sha256": "0000000000000000000000000000000000000000000000000000000000000000",
              "version": "0.0.0",
              "zip": "https://example.com/z.zip"
            }
          },
          "version": 1
        }

        """
        let l = try STLockfile.parse(lock)
        if l.text != lock { problems.append("lock:\n\(l.text)") }
        if STManifest().text != "{}\n" { problems.append("empty manifest \(STManifest().text)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: malformed stalk.json / stalk.lock name the file and the key") {
        let cases: [(String, String)] = [
            ("{\n  \"name\": 3\n}", "stalk.json: name: must be a string"),
            ("{\"name\": \"bad name\"}", "stalk.json: name: 'bad name' is not a valid name"),
            ("{\"version\": \"1.2\"}", "stalk.json: version: '1.2' is not a version"),
            ("{\"stalk\": \"> 1\"}", "stalk.json: stalk: '> 1' is not a version range"),
            ("{\"dependencies\": {\"A\": {\"git\": \"u\"}}}", "stalk.json: dependencies.A: a git dependency needs exactly one of \"version\" or \"rev\""),
            ("{\"dependencies\": {\"A\": {\"git\": \"u\", \"version\": \"^1\"}}}", "stalk.json: dependencies.A.version: '^1' is not a version range"),
            ("{\"dependencies\": {\"A\": {\"path\": \"x\", \"zip\": \"y\"}}}", "stalk.json: dependencies.A: needs exactly one of"),
            ("{\"dependencies\": {\"A\": {\"path\": \"x\", \"verison\": \"1\"}}}", "stalk.json: dependencies.A.verison: unknown key"),
            ("{\"dependencies\": {\"A\": {\"path\": \"x\", \"version\": \"1.0.0\"}}}", "stalk.json: dependencies.A: \"version\" and \"rev\" are only for git dependencies"),
            ("{\"prefix\": \"CT\"}", "stalk.json: prefix: must be an array of strings"),
            ("{\n  \"name\": \"A\",\n  }", "stalk.json: line 3, column 3:"),
        ]
        var problems: [String] = []
        for (text, want) in cases {
            do { _ = try STManifest.parse(text); problems.append("no error for \(text)") } catch {
                if !"\(error)".hasPrefix(want) { problems.append("\(text) → \(error)") }
            }
        }
        let lockCases: [(String, String)] = [
            ("{\"packages\": {}}", "stalk.lock: version: missing"),
            ("{\"packages\": {}, \"version\": 2}", "stalk.lock: version: format 2 is not supported"),
            ("{\"packages\": {\"A\": {\"path\": \"x\"}}, \"version\": 1}", "stalk.lock: packages.A.sha256: missing"),
            ("{\"packages\": {\"A\": {\"path\": \"x\", \"sha256\": \"\(String(repeating: "0", count: 64))\", \"extra\": 1}}, \"version\": 1}", "stalk.lock: packages.A.extra: unknown key"),
        ]
        for (text, want) in lockCases {
            do { _ = try STLockfile.parse(text); problems.append("no error for \(text)") } catch {
                if !"\(error)".hasPrefix(want) { problems.append("\(text) → \(error)") }
            }
        }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("stage7 packages: content hash ignores dot files, is stable, detects modified and missing packages") {
        var problems: [String] = []
        let d = tempDir("pkg-hash")
        write(d, "A/a.st", "NSObject subclass: PkHashA [ ]\n")
        write(d, "A/sub/b.stui", "{}\n")
        let h1 = try STPackageHash.of(directory: (d as NSString).appendingPathComponent("A"))
        write(d, "A/.DS_Store", "junk")
        write(d, "A/.git/config", "junk")
        let h2 = try STPackageHash.of(directory: (d as NSString).appendingPathComponent("A"))
        if h1 != h2 { problems.append("dot files changed the hash") }
        try FileManager.default.copyItem(atPath: (d as NSString).appendingPathComponent("A"), toPath: (d as NSString).appendingPathComponent("B"))
        if try STPackageHash.of(directory: (d as NSString).appendingPathComponent("B")) != h1 { problems.append("copy differs") }
        // Hand-checked value of the canonical rule (see the notes): two files, sorted by path.
        let a = "NSObject subclass: PkHashA [ ]\n", b = "{}\n"
        let manual = STPackageHash.of(data: Data("a.st\u{0}f\u{0}\(a.utf8.count)\u{0}\(a)sub/b.stui\u{0}f\u{0}\(b.utf8.count)\u{0}\(b)".utf8))
        if manual != h1 { problems.append("canonical rule: \(h1) vs \(manual)") }
        write(d, "B/a.st", "NSObject subclass: PkHashA [ x ]\n")
        if try STPackageHash.of(directory: (d as NSString).appendingPathComponent("B")) == h1 { problems.append("change not detected") }

        // Status of a project: ok, modified, missing, not in the lock.
        let p = tempDir("pkg-status")
        write(p, "main.st", "3\n")
        write(p, "Packages/Ok/ok.st", "NSObject subclass: PkStOk [ ]\n")
        write(p, "Packages/Mod/mod.st", "NSObject subclass: PkStMod [ ]\n")
        write(p, "Packages/Stray/s.st", "\"\"\n")
        let ok = try STPackageHash.of(directory: p + "/Packages/Ok"), mod = try STPackageHash.of(directory: p + "/Packages/Mod")
        var lock = STLockfile()
        for (n, h) in [("Ok", ok), ("Mod", mod), ("Gone", ok)] { lock.packages[n] = STLockEntry(location: .path("../x/\(n)"), version: STSemVer(1, 0, 0), sha256: h) }
        try lock.write(directory: p)
        write(p, "stalk.json", "{\"dependencies\": {\"Ok\": {\"path\": \"../x/Ok\"}, \"Mod\": {\"path\": \"../x/Mod\"}, \"Gone\": {\"path\": \"../x/Gone\"}}}")
        write(p, "Packages/Mod/mod.st", "NSObject subclass: PkStMod [ changed ]\n")
        let states = try STPackageCheck.statuses(root: p).map { "\($0.name)=\($0.state)" }
        if states != ["Gone=missing", "Mod=modified", "Ok=ok", "Stray=notInLock"] { problems.append("states \(states)") }
        let found = STPackageCheck.problems(root: p)
        let want = ["Packages/Gone is missing", "Packages/Mod differs from stalk.lock", "Packages/Stray is not in stalk.lock"]
        for w in want where !found.contains(where: { $0.hasPrefix(w) }) { problems.append("missing problem '\(w)' in \(found)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: resolution — newest version satisfying every range, transitive dependencies, lock preference, update") {
        var problems: [String] = []
        let f = FakeFetcher()
        f.add("git://a", "PkRA", "1.0.0"); f.add("git://a", "PkRA", "1.2.0"); f.add("git://a", "PkRA", "1.3.1"); f.add("git://a", "PkRA", "2.0.0")
        f.add("git://b", "PkRB", "0.9.0", deps: "\"PkRA\": {\"git\": \"git://a\", \"version\": \"~1.2.0\"}")
        let p = tempDir("pkg-resolve")
        write(p, "main.st", "3\n")
        write(p, "stalk.json", "{\"dependencies\": {\"PkRA\": {\"git\": \"git://a\", \"version\": \"^1.0.0\"}, \"PkRB\": {\"git\": \"git://b\", \"version\": \"^0.9.0\"}}}\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p, fetcher: f)
        let r = pkgRun(m, I) { try m.prepareInstall() }
        if let e = r.error { problems.append(e) }
        let lock = try STLockfile.read(directory: p)
        // ^1.0.0 and ~1.2.0 together: 1.2.0 (not 1.3.1, not 2.0.0).
        if lock?.packages["PkRA"]?.version != STSemVer(1, 2, 0) || lock?.packages["PkRB"]?.version != STSemVer(0, 9, 0) {
            problems.append("lock \(lock?.text ?? "nil")")
        }
        if !FileManager.default.fileExists(atPath: p + "/Packages/PkRA/PkRA.st") { problems.append("PkRA not installed") }
        // A new tag that satisfies everything: install keeps the locked 1.2.0, update takes it.
        f.add("git://a", "PkRA", "1.2.5")
        f.fetches = []
        pkgRun(m, I) { try m.prepareInstall() }
        if (try STLockfile.read(directory: p))?.packages["PkRA"]?.version != STSemVer(1, 2, 0) { problems.append("install did not keep the lock") }
        if !f.fetches.isEmpty { problems.append("install fetched although Packages/ matched: \(f.fetches)") }
        let u = pkgRun(m, I) { try m.prepareUpdate(["PkRA"]) }
        if (try STLockfile.read(directory: p))?.packages["PkRA"]?.version != STSemVer(1, 2, 5) { problems.append("update did not move to 1.2.5") }
        if u.plan?.changes.map({ $0.summary }) != ["update PkRA 1.2.0 -> 1.2.5 (git git://a)"] { problems.append("changes \(u.plan?.changes.map { $0.summary } ?? [])") }
        if readText(p, "Packages/PkRA/PkRA.st")?.contains("1.2.5") != true { problems.append("files not updated") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: resolution errors — who requires what; different sources; nothing changes") {
        var problems: [String] = []
        let f = FakeFetcher()
        f.add("git://c", "PkRC", "1.0.0"); f.add("git://c", "PkRC", "2.1.0")
        f.add("git://d", "PkRD", "1.0.0", deps: "\"PkRC\": {\"git\": \"git://c\", \"version\": \"^2.0.0\"}")
        f.add("git://e", "PkRE", "1.0.0", deps: "\"PkRC\": {\"git\": \"git://other\", \"version\": \"^1.0.0\"}")
        let p = tempDir("pkg-conflict")
        write(p, "main.st", "3\n")
        write(p, "stalk.json", "{\"dependencies\": {\"PkRC\": {\"git\": \"git://c\", \"version\": \"^1.0.0\"}, \"PkRD\": {\"git\": \"git://d\", \"version\": \"1.0.0\"}}}\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p, fetcher: f)
        let r = pkgRun(m, I) { try m.prepareInstall() }
        let want = """
        no version of PkRC satisfies every requirement:
          PkRD 1.0.0 requires ^2.0.0
          the application requires ^1.0.0
          available versions: 1.0.0, 2.1.0
        """
        if r.error != want { problems.append("conflict text:\n\(r.error ?? "no error")") }
        write(p, "stalk.json", "{\"dependencies\": {\"PkRC\": {\"git\": \"git://c\", \"version\": \"^1.0.0\"}, \"PkRE\": {\"git\": \"git://e\", \"version\": \"^1.0.0\"}}}\n")
        let r2 = pkgRun(m, I) { try m.prepareInstall() }
        let want2 = """
        PkRC is required from different sources:
          PkRE 1.0.0: git git://other ^1.0.0
          the application: git git://c ^1.0.0
        """
        if r2.error != want2 { problems.append("sources text:\n\(r2.error ?? "no error")") }
        // A dependency's name must match the package's own stalk.json.
        f.add("git://n", "PkRealName", "1.0.0")
        write(p, "stalk.json", "{\"dependencies\": {\"PkAlias\": {\"git\": \"git://n\", \"version\": \"^1.0.0\"}}}\n")
        let r3 = pkgRun(m, I) { try m.prepareInstall() }
        if r3.error?.contains("calls itself PkRealName in its stalk.json, but it is required as PkAlias") != true { problems.append("name: \(r3.error ?? "none")") }
        if FileManager.default.fileExists(atPath: p + "/Packages") || FileManager.default.fileExists(atPath: p + "/stalk.lock") { problems.append("something was written") }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: (p as NSString).deletingLastPathComponent)) ?? []).filter { $0.hasPrefix(".stalk-test-pkg-conflict") }
        if !leftovers.isEmpty { problems.append("staging folders left: \(leftovers)") }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("stage7 packages: add/remove; collisions refuse the change and leave Packages/, stalk.json and stalk.lock untouched") {
        var problems: [String] = []
        let fm = FileManager.default
        let p = tempDir("pkg-refuse"), src = tempDir("pkg-refuse-src")
        write(src, "PkGood/stalk.json", packageManifest("PkGood", "1.0.0"))
        write(src, "PkGood/Good.st", "NSObject subclass: PkGoodThing [ ]\nNSString extend [ pkGoodShout [ ^ self ] ]\nNSString class extend [ pkGoodMake [ ^ 'x' ] ]\n")
        write(src, "PkBad/stalk.json", packageManifest("PkBad", "2.0.0"))
        write(src, "PkBad/Bad.st", "NSObject subclass: PkRefuseHelper [ ]\n")
        write(p, "main.st", "3\n")
        write(p, "Helper.st", "NSObject subclass: PkRefuseHelper [ ]\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p)
        let r = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: src + "/PkGood")) }
        if let e = r.error { problems.append("add good: \(e)") }
        if r.plan?.newClasses.map({ "\($0.package):\($0.className)" }) != ["PkGood:PkGoodThing"] { problems.append("classes \(String(describing: r.plan?.newClasses))") }
        let exts = r.plan?.extensionsOfExistingClasses.map { "\($0.className): \($0.selectors.joined(separator: " "))" } ?? []
        if exts != ["NSString: pkGoodShout", "NSString class: pkGoodMake"] { problems.append("extensions \(exts)") }
        if readText(p, "stalk.json") != "{\n  \"dependencies\": {\n    \"PkGood\": {\n      \"path\": \"../stalk-test-pkg-refuse-src-\(getpid())/PkGood\"\n    }\n  }\n}\n" {
            problems.append("stalk.json:\n\(readText(p, "stalk.json") ?? "nil")")
        }
        let before = [readText(p, "stalk.json"), readText(p, "stalk.lock"), try? STPackageHash.of(directory: p + "/Packages")]
        let bad = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: src + "/PkBad")) }
        let texts = bad.plan?.collisions.map { $0.messageText ?? "" } ?? []
        if texts != ["PkRefuseHelper is defined in both Packages/PkBad/Bad.st:1 and Helper.st:1"] { problems.append("collisions \(texts) \(bad.error ?? "")") }
        if bad.plan?.canApply != false { problems.append("plan with a collision is applicable") }
        // Applying it anyway is refused.
        if let prepared = try? m.prepareAdd(STAddRequest(location: src + "/PkBad")), let plan = try? m.plan(prepared, interpreter: I) {
            do { try m.apply(plan); problems.append("apply accepted a collision") } catch {}
            m.discard(prepared)
        }
        let after = [readText(p, "stalk.json"), readText(p, "stalk.lock"), try? STPackageHash.of(directory: p + "/Packages")]
        if before != after { problems.append("project changed by a refused add") }
        if fm.fileExists(atPath: p + "/Packages/PkBad") { problems.append("PkBad installed") }
        // Remove.
        let rm = pkgRun(m, I) { try m.prepareRemove("PkGood") }
        if let e = rm.error { problems.append("remove: \(e)") }
        if fm.fileExists(atPath: p + "/Packages") || readText(p, "stalk.lock") != "{\n  \"packages\": {},\n  \"version\": 1\n}\n" || readText(p, "stalk.json") != "{}\n" {
            problems.append("after remove: \(readText(p, "stalk.lock") ?? "nil") \(readText(p, "stalk.json") ?? "nil")")
        }
        let leftovers = ((try? fm.contentsOfDirectory(atPath: (p as NSString).deletingLastPathComponent)) ?? []).filter { $0.hasPrefix(".stalk-test-pkg-refuse") }
        if !leftovers.isEmpty { problems.append("staging folders left: \(leftovers)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: remove refuses a package another one requires; modified and unmanaged folders need --force") {
        var problems: [String] = []
        let p = tempDir("pkg-guard"), src = tempDir("pkg-guard-src")
        write(src, "PkGLow/stalk.json", packageManifest("PkGLow", "1.0.0"))
        write(src, "PkGLow/Low.st", "NSObject subclass: PkGLowThing [ ]\n")
        write(src, "PkGHigh/stalk.json", packageManifest("PkGHigh", "1.0.0", deps: "\"PkGLow\": {\"path\": \"../PkGLow\"}"))
        write(src, "PkGHigh/High.st", "PkGLowThing subclass: PkGHighThing [ ]\n")
        write(p, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        let m = testManager(p)
        for d in ["PkGLow", "PkGHigh"] {
            if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: src + "/" + d)) }).error { problems.append("add \(d): \(e)") }
        }
        let rm = pkgRun(m, I) { try m.prepareRemove("PkGLow") }
        if rm.error != "PkGLow is still required by PkGHigh; remove it first" { problems.append("remove: \(rm.error ?? "no error")") }
        // Locally modified: install refuses, --force restores.
        write(p, "Packages/PkGLow/Low.st", "NSObject subclass: PkGLowThing [ edited ]\n")
        let inst = pkgRun(m, I) { try m.prepareInstall() }
        if inst.error?.hasPrefix("Packages/PkGLow was modified locally") != true { problems.append("install over a modification: \(inst.error ?? "no error")") }
        m.force = true
        if let e = pkgRun(m, I, { try m.prepareInstall() }).error { problems.append("forced install: \(e)") }
        if readText(p, "Packages/PkGLow/Low.st")?.contains("edited") != false { problems.append("not restored") }
        m.force = false
        write(p, "Packages/Stray/s.st", "\"\"\n")
        let stray = pkgRun(m, I) { try m.prepareInstall() }
        if stray.error?.hasPrefix("Packages/Stray is not in stalk.lock") != true { problems.append("unmanaged: \(stray.error ?? "no error")") }
        if !STPackageCheck.problems(root: p).contains(where: { $0.hasPrefix("Packages/Stray is not in stalk.lock") }) { problems.append("check") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }
}
