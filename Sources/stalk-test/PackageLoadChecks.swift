import Foundation
import STalkCore
import STalkPackages

// Stage 7, step 2: loading Packages/ (STalkCore), the stalk pkg command line, the example of chapter 27.

func runPackageLoadChecks() {
    runnerCheck("stage7 packages: load order follows the manifests; package files apply definitions only; nested main.st is not the project's") {
        var problems: [String] = []
        let d = tempDir("pkg-load")
        // PkLdBase ← PkLdMid ← app. Names sort the other way round, so only the manifests give the order.
        write(d, "Packages/ZBase/stalk.json", packageManifest("ZBase", "1.0.0"))
        write(d, "Packages/ZBase/Base.st", "NSObject subclass: PkLdBase [ PkLdBase class >> who [ ^ 'base' ] ]\nTranscript showCr: 'base statement ran'.\n")
        write(d, "Packages/AMid/stalk.json", packageManifest("AMid", "1.0.0", deps: "\"ZBase\": {\"path\": \"../ZBase\"}"))
        write(d, "Packages/AMid/Mid.st", "PkLdBase subclass: PkLdMid [ PkLdMid class >> who [ ^ 'mid' ] ]\n")
        write(d, "Packages/AMid/main.st", "PkLdMid extend [ fromMain [ ^ 'main.st of a package' ] ]\nTranscript showCr: 'package main ran'.\n")
        write(d, "Packages/AMid/sub/Deep.st", "PkLdMid subclass: PkLdDeep [ ]\n")
        // A file directly in Packages/ belongs to no package and is not loaded.
        write(d, "Packages/Loose.st", "Transcript showCr: 'loose ran'.\n")
        // A vendored copy with its own stalk.json is not part of the application.
        write(d, "vendor/ZBase/stalk.json", packageManifest("ZBase", "1.0.0"))
        write(d, "vendor/ZBase/Base.st", "NSObject subclass: PkLdBase [ ]\n")
        write(d, "App.st", "PkLdMid subclass: PkLdApp [ ]\n")
        write(d, "main.st", "Transcript showCr: PkLdBase who, ' ', PkLdMid who, ' ', PkLdMid new fromMain, ' ', PkLdApp superclass name.\n")
        var transcript = "", errors: [STError] = []
        let I = pkgQuietInterpreter(transcript: &transcript, errors: &errors)
        let project = STProject(root: d, interpreter: I)
        let result = project.load()
        if !result.isEmpty { problems.append("errors: \(result.map { $0.fullDescription })") }
        let want = """
        Base.st in package ZBase: 1 top-level statement not run
        main.st in package AMid: 1 top-level statement not run
        base mid main.st of a package PkLdMid

        """
        if transcript != want { problems.append("transcript:\n\(transcript)") }
        if NSClassFromString("PkLdDeep") == nil { problems.append("a file in a package subfolder was not loaded") }
        let rel = project.files.map { String($0.dropFirst(project.root.count + 1)) }
        if rel != ["App.st", "main.st", "Packages/AMid/Mid.st", "Packages/AMid/main.st", "Packages/AMid/sub/Deep.st", "Packages/ZBase/Base.st"] { problems.append("files \(rel)") }
        // fileInDirectory: the same rules.
        transcript = ""
        let J = pkgQuietInterpreter(transcript: &transcript)
        do { try J.fileInDirectory(d) } catch let e as STError { problems.append("fileInDirectory: \(e.fullDescription)") }
        if transcript != want { problems.append("fileInDirectory transcript:\n\(transcript)") }
        // A reload of a package file stays definitions only.
        transcript = ""
        if let e = project.reload(d + "/Packages/ZBase/Base.st") { problems.append("reload: \(e.fullDescription)") }
        if transcript != "reloaded Base.st (1 top-level statement not re-run)\n" { problems.append("reload transcript \(transcript)") }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("stage7 packages: missing dependency and cycles are errors (stalk pkg install hint); other packages still load") {
        var problems: [String] = []
        let d = tempDir("pkg-missing")
        write(d, "Packages/PkMsA/stalk.json", packageManifest("PkMsA", "1.0.0", deps: "\"PkMsNowhere\": {\"git\": \"https://example.com/x\", \"version\": \"^1.0.0\"}"))
        write(d, "Packages/PkMsA/A.st", "NSObject subclass: PkMsAThing [ ]\n")
        write(d, "Packages/PkMsB/stalk.json", packageManifest("PkMsB", "1.0.0", deps: "\"PkMsA\": {\"path\": \"../PkMsA\"}"))
        write(d, "Packages/PkMsB/B.st", "NSObject subclass: PkMsBThing [ ]\n")
        write(d, "Packages/PkMsC/C.st", "NSObject subclass: PkMsCThing [ ]\n")
        write(d, "Packages/PkCyX/stalk.json", packageManifest("PkCyX", "1.0.0", deps: "\"PkCyY\": {\"path\": \"../PkCyY\"}"))
        write(d, "Packages/PkCyX/X.st", "NSObject subclass: PkCyXThing [ ]\n")
        write(d, "Packages/PkCyY/stalk.json", packageManifest("PkCyY", "1.0.0", deps: "\"PkCyX\": {\"path\": \"../PkCyX\"}"))
        write(d, "Packages/PkCyY/Y.st", "NSObject subclass: PkCyYThing [ ]\n")
        write(d, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        let texts = STProject(root: d, interpreter: I).load().map { $0.effectiveMessageText }
        let want = [
            "package PkMsA depends on PkMsNowhere, which is not in Packages/; run `stalk pkg install`",
            "package PkMsB is not loaded: it depends on PkMsA, which could not be loaded",
            "packages depend on each other in a cycle: PkCyX, PkCyY (none of them is loaded)",
        ]
        if texts != want { problems.append("errors \(texts)") }
        if NSClassFromString("PkMsCThing") == nil { problems.append("the independent package was not loaded") }
        if NSClassFromString("PkMsAThing") != nil || NSClassFromString("PkCyXThing") != nil { problems.append("a broken package was loaded") }
        do { try pkgQuietInterpreter().fileInDirectory(d); problems.append("fileInDirectory: no error") } catch let e as STError {
            if !e.effectiveMessageText.hasPrefix(want[0]) { problems.append("fileInDirectory: \(e.effectiveMessageText)") }
        }
        let check = STPackageCheck.problems(root: d)
        if !check.contains(want[0]) || !check.contains(want[2]) { problems.append("check \(check)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: collisions between packages and the application; a package may not replace a Cocoa method") {
        var problems: [String] = []
        let d = tempDir("pkg-collide")
        write(d, "Packages/PkClA/A.st", "NSObject subclass: PkClShared [ ]\n")
        write(d, "Packages/PkClB/B.st", "NSString extend [ pkClShout [ ^ 'B' ] ]\n")
        write(d, "Mine.st", "NSObject subclass: PkClShared [ ]\nNSString extend [ pkClShout [ ^ 'app' ] ]\n")
        write(d, "main.st", "3\n")
        let I0 = pkgQuietInterpreter()
        let texts = STProject(root: d, interpreter: I0).load().map { $0.effectiveMessageText }
        let want = ["PkClShared is defined in both Packages/PkClA/A.st:1 and Mine.st:1", "NSString>>pkClShout is defined in both Packages/PkClB/B.st:1 and Mine.st:2"]
        if texts != want { problems.append("collisions \(texts)") }

        // Replacing -[NSString length] from a package: an error, and nothing of that file is applied.
        let c = tempDir("pkg-cocoa")
        write(c, "Packages/PkCocoa/Bad.st", "NSObject subclass: PkCocoaEarlier [ ]\nNSString extend [ pkCocoaFine [ ^ 1 ] ]\nNSString extend [ length [ ^ 0 ] ]\n")
        write(c, "main.st", "3\n")
        var warnings: [String] = []
        let I = pkgQuietInterpreter(warnings: &warnings)
        let errs = STProject(root: c, interpreter: I).load()
        let msg = errs.map { $0.fullDescription }
        if msg.count != 1 || !msg[0].contains("-[NSString length] would replace an existing Objective-C method; packages may not do that (package PkCocoa)") {
            problems.append("errors \(msg)")
        }
        if let e = errs.first as? STSyntaxError, e.line != 3 || !(e.file ?? "").hasSuffix("Packages/PkCocoa/Bad.st") { problems.append("location \(e.file ?? ""):\(e.line)") }
        if NSClassFromString("PkCocoaEarlier") != nil || evalString(I, "'abc' respondsToSelector: #pkCocoaFine") != "false" { problems.append("part of the file was applied") }
        if evalString(I, "'abc' length") != "3" { problems.append("length was replaced") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: the plan finds a package that replaces a Cocoa method (both sides), with the loader's test; apply refuses; package and app classes are not Cocoa") {
        var problems: [String] = []
        let src = tempDir("pkg-rude-src"), p = tempDir("pkg-rude-app")
        write(src, "PkRude/Rude.st", "NSString extend [\n    pkRudeFine [ ^ 1 ]\n    length [ ^ 0 ]\n]\nNSString class extend [\n    string [ ^ nil ]\n]\n")
        write(p, "App.st", "NSObject subclass: PkRpApp [ ]\n")
        write(p, "main.st", "3\n")
        let I = pkgQuietInterpreter()
        if !STProject(root: p, interpreter: I).load().isEmpty { problems.append("the app did not load") }
        let m = testManager(p)
        let r = pkgRun(m, I) { try m.prepareAdd(STAddRequest(location: src + "/PkRude")) }
        let reps = r.plan?.cocoaReplacements ?? []
        let got = reps.map { "\($0.methodName) \(($0.file as NSString).lastPathComponent):\($0.line):\($0.column) \($0.package)" }
        if got != ["-[NSString length] Rude.st:3:5 PkRude", "+[NSString string] Rude.st:6:5 PkRude"] { problems.append("replacements \(got) \(r.error ?? "")") }
        if r.plan?.canApply != false || r.plan?.collisions.isEmpty != true { problems.append("the plan is applicable or has collisions") }
        if let plan = r.plan {
            do { try m.apply(plan); problems.append("apply did not refuse") } catch {
                if "\(error)" != "the change was not applied: it would cause 2 replaced Objective-C methods" { problems.append("apply: \(error)") }
            }
        }
        for f in ["Packages", "stalk.json", "stalk.lock"] where FileManager.default.fileExists(atPath: p + "/" + f) { problems.append("\(f) was written") }
        if ((try? FileManager.default.contentsOfDirectory(atPath: (p as NSString).deletingLastPathComponent)) ?? []).contains(where: { $0.hasPrefix(".stalk-test-pkg-rude-app") }) { problems.append("staging left behind") }
        if evalString(I, "'abc' length") != "3" { problems.append("length was replaced") }

        // The same files installed by hand: the loader's error is the plan's message (one test, no disagreement).
        write(p, "Packages/PkRude/Rude.st", readText(src, "PkRude/Rude.st") ?? "")
        let fromCheck = (try? I.cocoaReplacements(inDirectory: p))?.map { $0.message } ?? []
        let I2 = pkgQuietInterpreter()
        let loadErrors = STProject(root: p, interpreter: I2).load().map { $0.effectiveMessageText }
        if fromCheck.count != 2 || loadErrors.count != 1 || !loadErrors[0].hasSuffix(fromCheck[0]) { problems.append("loader \(loadErrors) vs check \(fromCheck)") }
        try? FileManager.default.removeItem(atPath: p + "/Packages")

        // Extensions of a class of the application (loaded in I) or of the package itself: not Cocoa replacements.
        write(src, "PkNice/Thing.st", "NSObject subclass: PkRpNiceThing [ ]\n")
        write(src, "PkNice/Ext.st", "PkRpNiceThing extend [ description [ ^ 'nice' ] ]\nPkRpApp extend [ description [ ^ 'app' ]  respondsToSelector: s [ ^ true ] ]\n")
        let m2 = testManager(p)
        let nice = pkgRun(m2, I, apply: false) { try m2.prepareAdd(STAddRequest(location: src + "/PkNice")) }
        if nice.plan?.canApply != true || nice.plan?.cocoaReplacements.isEmpty != true {
            problems.append("package/app classes: \(nice.plan?.cocoaReplacements.map { $0.message } ?? []) \(nice.error ?? "")")
        }

        // The built stalk: add (and --dry-run) refuse with their own heading; check reports installed ones.
        let stalk = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("stalk").path
        if FileManager.default.isExecutableFile(atPath: stalk) {
            let env = ["STALK_PACKAGE_CACHE": tempDir("pkg-rude-cache")]
            let heading = "Packages may not replace methods of Objective-C classes (nothing was changed):\n  -[NSString length] in Packages/PkRude/Rude.st:3 (package PkRude)\n  +[NSString string] in Packages/PkRude/Rude.st:6 (package PkRude)\n"
            for extra in [[], ["--dry-run"]] {
                let add = runTool(stalk, ["pkg", "add", src + "/PkRude", "--project", p] + extra, env: env)
                if add.0 != 1 || !add.1.hasSuffix(heading) || FileManager.default.fileExists(atPath: p + "/stalk.json") { problems.append("add \(extra): \(add.0) \(add.1)") }
            }
            write(p, "Packages/PkRude/Rude.st", readText(src, "PkRude/Rude.st") ?? "")
            let check = runTool(stalk, ["pkg", "check", "--project", p], env: env)
            if check.0 != 1 || !check.1.contains("problem: -[NSString length] in Packages/PkRude/Rude.st:3 (package PkRude) would replace an existing Objective-C method; packages may not do that\n") {
                problems.append("check: \(check.0) \(check.1)")
            }
        }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("stage7 packages: packages listed in stalk.lock (or stalk.json) but missing from Packages/ are one error, before anything runs") {
        var problems: [String] = []
        let src = tempDir("pkg-ni-src"), p = tempDir("pkg-ni-app")
        write(src, "PkNiA/stalk.json", packageManifest("PkNiA", "1.0.0"))
        write(src, "PkNiA/A.st", "NSObject subclass: PkNiAThing [ ]\n")
        write(src, "PkNiB/stalk.json", packageManifest("PkNiB", "1.0.0", deps: "\"PkNiA\": {\"path\": \"../PkNiA\"}"))
        write(src, "PkNiB/B.st", "PkNiAThing subclass: PkNiBThing [ ]\n")
        write(p, "App.st", "NSObject subclass: PkNiApp [ ]\n")
        write(p, "main.st", "Transcript showCr: PkNiBThing name.\n")
        let m = testManager(p)
        let I = pkgQuietInterpreter()
        if let e = pkgRun(m, I, { try m.prepareAdd(STAddRequest(location: src + "/PkNiB")) }).error { problems.append("add: \(e)") }
        var keep: [STInterpreter] = []
        func load() -> [String] {
            let J = pkgQuietInterpreter()
            keep.append(J)
            return STProject(root: p, interpreter: J).load().map { $0.effectiveMessageText }
        }
        func fileIn() -> (String, String) {
            var transcript = ""
            let J = pkgQuietInterpreter(transcript: &transcript)
            keep.append(J)
            do { try J.fileInDirectory(p); return ("no error", transcript) } catch let e as STError {
                return (e.effectiveMessageText, transcript)
            } catch { return ("\(error)", transcript) }
        }
        // A dependency of a package is missing: one message (not also "PkNiB depends on PkNiA, which is not in Packages/").
        try? FileManager.default.removeItem(atPath: p + "/Packages/PkNiA")
        let one = "package PkNiA is not installed (it is listed in stalk.lock), so PkNiB is not loaded either; run `stalk pkg install`"
        // load() reports it first, then loads what it can (main.st still runs, as with other package errors).
        let undefined = "undefined global 'PkNiBThing' (not a class and not set in Smalltalk)"
        if load() != [one, undefined] { problems.append("load \(load())") }
        if NSClassFromString("PkNiApp") == nil { problems.append("the application's other files were not loaded") }
        if fileIn() != (one, "") { problems.append("fileInDirectory \(fileIn())") }
        let check = STPackageCheck.problems(root: p)
        if check != ["Packages/PkNiA is missing; run `stalk pkg install`"] { problems.append("check \(check)") }
        // Packages/ missing altogether (a fresh clone): every locked package is named.
        try? FileManager.default.removeItem(atPath: p + "/Packages")
        let both = "packages PkNiA, PkNiB are not installed (they are listed in stalk.lock); run `stalk pkg install`"
        if load() != [both, undefined] || fileIn() != (both, "") { problems.append("no Packages/: \(load()) \(fileIn())") }
        // No lock: the dependencies of stalk.json.
        try? FileManager.default.removeItem(atPath: p + "/stalk.lock")
        let json = "package PkNiB is not installed (it is listed in stalk.json); run `stalk pkg install`"
        if load() != [json, undefined] || fileIn() != (json, "") { problems.append("no lock: \(load()) \(fileIn())") }
        // A malformed manifest keeps its own behaviour (no "not installed" guess).
        write(p, "stalk.json", "{\n")
        if load().contains(where: { $0.contains("not installed") }) { problems.append("malformed manifest: \(load())") }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("stage7 packages: a package finds its folder (class variable from sys currentFile, sys packageDirectory:)") {
        var problems: [String] = []
        let d = tempDir("pkg-dir")
        write(d, "Packages/PkDirKit/Kit.st", "NSObject subclass: PkDirKit [\n    Dir := sys currentFile stringByDeletingLastPathComponent.\n    PkDirKit class >> directory [ ^ Dir ]\n]\n")
        write(d, "Packages/PkDirKit/Panel.stui", "{}\n")
        write(d, "main.st", "Smalltalk at: #PkDirFromMain put: (sys packageDirectory: 'PkDirKit').\n")
        let I = pkgQuietInterpreter()
        let errs = STProject(root: d, interpreter: I).load()
        if !errs.isEmpty { problems.append("errors \(errs.map { $0.fullDescription })") }
        let expected = (d as NSString).resolvingSymlinksInPath + "/Packages/PkDirKit"
        let viaClass = evalString(I, "PkDirKit directory")
        if (viaClass.dropFirst().dropLast() as Substring).replacingOccurrences(of: "/private", with: "") != expected.replacingOccurrences(of: "/private", with: "") {
            problems.append("class variable \(viaClass)")
        }
        if evalString(I, "Smalltalk at: #PkDirFromMain") != "'\(expected)'" { problems.append("packageDirectory: \(evalString(I, "Smalltalk at: #PkDirFromMain"))") }
        let missing = evalString(I, "sys packageDirectory: 'Nope'")
        if !missing.contains("no package named 'Nope' (Packages/Nope)") { problems.append("missing: \(missing)") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }

    runnerCheck("stage7 packages: stalk pkg (the built stalk) — add, list, check, run, remove; other arguments unchanged") {
        let stalk = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("stalk").path
        guard FileManager.default.isExecutableFile(atPath: stalk) else { return (true, "SKIP: no stalk executable next to stalk-test (run `swift build`)") }
        var problems: [String] = []
        let src = tempDir("pkg-cli-src"), p = tempDir("pkg-cli-app")
        write(src, "PkCliKit/stalk.json", packageManifest("PkCliKit", "1.4.0"))
        write(src, "PkCliKit/Kit.st", "NSObject subclass: PkCliKit [ PkCliKit class >> hi [ ^ 'hi from the package' ] ]\n")
        write(p, "main.st", "Transcript showCr: PkCliKit hi.\n")
        let env = ["STALK_PACKAGE_CACHE": tempDir("pkg-cli-cache")]
        let add = runTool(stalk, ["pkg", "add", src + "/PkCliKit", "--project", p], env: env)
        if add.0 != 0 || !add.1.contains("add PkCliKit 1.4.0 (path ../stalk-test-pkg-cli-src-\(getpid())/PkCliKit)") { problems.append("add: \(add.1)") }
        let list = runTool(stalk, ["pkg", "list"], in: p, env: env)
        if list.0 != 0 || !list.1.contains("PkCliKit  1.4.0  path ../stalk-test-pkg-cli-src-\(getpid())/PkCliKit  ok") { problems.append("list: \(list.1)") }
        let check = runTool(stalk, ["pkg", "check", "--project", p], env: env)
        if check.0 != 0 || check.1 != "ok: 1 package, stalk.lock matches Packages/, no name collisions\n" { problems.append("check: \(check.1)") }
        let run = runTool(stalk, [p])
        if run.0 != 0 || run.1 != "hi from the package\nTranscript\n" { problems.append("run: \(run.1)") }
        write(p, "Packages/PkCliKit/Kit.st", "\"edited\"\n")
        let bad = runTool(stalk, ["pkg", "check", "--project", p], env: env)
        if bad.0 != 1 || !bad.1.contains("problem: Packages/PkCliKit differs from stalk.lock (modified locally)") { problems.append("check modified: \(bad.0) \(bad.1)") }
        let rm = runTool(stalk, ["pkg", "remove", "PkCliKit", "--project", p, "--force"], env: env)
        if rm.0 != 0 || FileManager.default.fileExists(atPath: p + "/Packages") { problems.append("remove: \(rm.1)") }
        let usage = runTool(stalk, ["pkg"])
        if usage.0 != 2 || !usage.1.contains("stalk pkg add") { problems.append("usage \(usage)") }
        let expr = runTool(stalk, ["-e", "3 + 4"])
        if expr.1 != "7\n" { problems.append("-e: \(expr.1)") }
        return (problems.isEmpty, problems.joined(separator: "\n"))
    }

    runnerCheck("example 27_Packages: runs out of the box; stalk.lock matches Packages/") {
        let dir = (root as NSString).appendingPathComponent("Examples/27_Packages")
        var problems = STPackageCheck.problems(root: dir)
        var transcript = ""
        let I = pkgQuietInterpreter(transcript: &transcript)
        do { try I.fileInDirectory(dir) } catch let e as STError { problems.append(e.fullDescription) }
        let want = "こんにちは, Alice!\nBonjour, Bob!\nPACKAGES!\n#('en' 'fr' 'ja')\nGreeting\n"
        if transcript != want { problems.append("transcript:\n\(transcript)") }
        if let lock = try STLockfile.read(directory: dir), let text = readText(dir, "stalk.lock"), lock.text != text { problems.append("stalk.lock is not canonical") }
        if let m = try STManifest.read(directory: dir), let text = readText(dir, "stalk.json"), m.text != text { problems.append("stalk.json is not canonical") }
        return (problems.isEmpty, problems.joined(separator: "; "))
    }
}
