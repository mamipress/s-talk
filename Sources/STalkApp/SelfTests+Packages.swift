import AppKit
import STalkCore
import STalkKit
import STalkPackages
import STalkPackagesUI

/// Stage 7, step 3: the Packages section of the project outline, the package-file banner, the Packages window,
/// the Add… and confirmation sheets, cancellation, and clickable collision places. No network: packages come from
/// folders and `file://` Git repositories in temporary folders, with a temporary download cache.
extension SelfTests {
    static var packagesUI: [STSelfTest.Scenario] {
        [
            .init("packages-outline", packagesOutline),
            .init("packages-window", packagesWindow),
            .init("packages-add-folder", packagesAddFolder),
            .init("packages-collision", packagesCollision),
            .init("packages-cocoa", packagesCocoa),
            .init("packages-remove", packagesRemove),
            .init("packages-cancel", packagesCancel),
            .init("packages-error-links", packagesErrorLinks),
        ]
    }

    // MARK: helpers

    static func pkgTempDir(_ name: String) -> String {
        let d = (NSTemporaryDirectory() as NSString).appendingPathComponent("stalk-pkgui-\(name)-\(getpid())")
        try? FileManager.default.removeItem(atPath: d)
        try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true)
        return (d as NSString).resolvingSymlinksInPath
    }

    /// Writes files (relative path → text) below a folder.
    static func writeTree(_ dir: String, _ files: [String: String]) {
        for (rel, text) in files {
            let p = (dir as NSString).appendingPathComponent(rel)
            try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            writeFile(p, text)
        }
    }

    @discardableResult
    static func git(_ args: [String], in dir: String) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "-c", "user.name=selftest", "-c", "user.email=selftest@example.invalid", "-c", "commit.gpgsign=false",
                       "-c", "tag.gpgsign=false", "-c", "init.defaultBranch=main"] + args
        p.currentDirectoryURL = URL(fileURLWithPath: dir)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    static func commitAndTag(_ repo: String, _ tag: String) {
        git(["add", "-A"], in: repo)
        git(["commit", "-qm", tag], in: repo)
        git(["tag", tag], in: repo)
    }

    /// A package project copied from Examples/27_Packages (one path package, Greeting 1.0.0, state ok).
    static func packagesExample(_ t: STSelfTest) -> String? {
        guard let dir = copyExample("27_Packages") else { t.fail("cannot copy Examples/27_Packages"); return nil }
        return (dir as NSString).resolvingSymlinksInPath
    }

    /// Runs a scenario body with a temporary download cache (never the user's).
    static func withTemporaryCache(_ name: String, _ body: (String) -> Void) {
        let cache = pkgTempDir("cache-" + name)
        let saved = STalkPackagesUI.cacheDirectory
        STalkPackagesUI.cacheDirectory = cache
        defer { STalkPackagesUI.cacheDirectory = saved; try? FileManager.default.removeItem(atPath: cache) }
        body(cache)
    }

    static func waitForPlan(_ t: STSelfTest, _ pk: PackagesWindowController) -> PackagePlanSheet? {
        t.wait(30) { pk.operation == nil || pk.operation?.planSheet != nil }
        t.pump(0.2)
        return pk.operation?.planSheet
    }

    // MARK: outline and banner

    static func packagesOutline(_ t: STSelfTest) {
        guard let dir = packagesExample(t) else { return }
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        let lines = pw.outlineLines
        t.check(lines.first == "main.st" && !lines.contains("Packages/Greeting/Greeting.st"), "the project's own files come first; package files are not among them", "\(lines)")
        let expected = ["Packages", "  Greeting 1.0.0", "    Greeting.st", "      GRGreeter", "        class language:", "        greet:", "      NSString extend", "        gr_shout"]
        t.check(expected.allSatisfy(lines.contains), "a Packages section: package → file → classes → methods", "\(lines)")
        t.check(lines.firstIndex(of: "Packages")! > lines.firstIndex(of: "main.st")!, "the Packages section is below the project's files")
        let file = (dir as NSString).appendingPathComponent("Packages/Greeting/Greeting.st")
        t.check(pw.selectMethod("greet:", inFile: "Greeting.st"), "a method of a package can be selected in the outline")
        t.check(pw.currentFile == file && selectedText(pw.editor).hasPrefix("greet:"), "selecting it shows the package file", selectedText(pw.editor))
        t.check(pw.packageBannerText == "Greeting 1.0.0 — a package file. Changes are lost when the package is updated.",
                "the banner names the package and version", pw.packageBannerText ?? "no banner")
        t.snapshot(pw.window, "packages-outline")
        // Accepting an edit asks first; Cancel leaves the file alone.
        let original = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        var asked = 0
        pw.packageEditConfirmation = { _ in asked += 1; return false }
        pw.editor.insertText("\"edited in the IDE\"\n", replacementRange: NSRange(location: 0, length: 0))
        pw.accept()
        t.check(asked == 1 && (try? String(contentsOfFile: file, encoding: .utf8)) == original && pw.isDirty,
                "Cancel: the package file is not changed and the edit stays in the editor")
        pw.packageEditConfirmation = { _ in asked += 1; return true }
        let err = pw.accept()
        t.check(asked == 2 && err == nil && (try? String(contentsOfFile: file, encoding: .utf8))?.hasPrefix("\"edited in the IDE\"") == true,
                "Change Anyway: the file is saved and filed in", err?.report ?? "")
        t.check(pw.packageStatuses["Greeting"]?.state == .modified, "the package is now modified locally")
        t.check(pw.outlineLines.contains("  Greeting 1.0.0 (modified locally)"), "the outline shows the state", "\(pw.outlineLines)")
        t.check(pw.packageBannerText?.contains("a package file, modified locally.") == true, "the banner says so", pw.packageBannerText ?? "")
        pw.editor.insertText(" ", replacementRange: NSRange(location: 0, length: 0))
        pw.accept()
        t.check(asked == 2, "a package that is already modified locally is not asked about again")
        pw.open(file: (dir as NSString).appendingPathComponent("main.st"), select: nil)
        t.check(pw.packageBannerText == nil, "no banner for the project's own files")
        pw.open(file: file, select: nil)
        t.snapshot(pw.window, "packages-banner-modified")
        // The class browser names where a class comes from.
        let b = STalk.shared.browse(nil)
        t.wait(30) { b.isLoaded }
        if b.select(className: "GRGreeter") {
            t.check(b.detailText.contains("(package Greeting)"), "the class browser names the package of a class", b.detailText)
            t.check(b.select(method: "greet:") && b.detailText.contains("Greeting.st:") && b.detailText.contains("(package Greeting)"),
                    "and of a method", b.detailText)
            t.snapshot(b.window, "packages-browser-origin")
        } else { t.fail("GRGreeter is not in the class browser") }
        b.window?.close()
        pw.window?.close()
    }

    // MARK: Packages window

    /// A Git repository (file://) of a package DateKit with the tag v1.0.0; answers its folder.
    static func makeDateKitRepo() -> String {
        let repo = pkgTempDir("datekit-repo")
        git(["init", "-q"], in: repo)
        writeTree(repo, [
            "stalk.json": "{\n  \"description\": \"Calendar helpers\",\n  \"license\": \"MIT\",\n  \"name\": \"DateKit\",\n  \"version\": \"1.0.0\"\n}\n",
            "DateKit.st": """
            NSObject subclass: DKCalendar [
                DKCalendar class >> version [ ^ '1.0' ]
            ]
            NSDate extend [
                dk_isWeekend [ ^ false ]
            ]

            """,
        ])
        commitAndTag(repo, "v1.0.0")
        return repo
    }

    static func packagesWindow(_ t: STSelfTest) {
        withTemporaryCache("window") { cache in
            guard let dir = packagesExample(t) else { return }
            let repo = makeDateKitRepo()
            defer { try? FileManager.default.removeItem(atPath: repo) }
            // Add DateKit 1.0.0 with the package manager (as `stalk pkg add` would), then publish 1.1.0.
            do {
                let m = STPackageManager(root: dir, cacheDirectory: cache)
                let prepared = try m.prepareAdd(STAddRequest(location: "file://" + repo))
                try m.apply(try m.plan(prepared, interpreter: STalk.shared.interpreter))
            } catch { t.fail("could not add DateKit: \(error)"); return }
            writeTree(repo, [
                "stalk.json": "{\n  \"description\": \"Calendar helpers\",\n  \"license\": \"MIT\",\n  \"name\": \"DateKit\",\n  \"version\": \"1.1.0\"\n}\n",
                "DateKit.st": """
                NSObject subclass: DKCalendar [
                    DKCalendar class >> version [ ^ '1.1' ]
                ]
                NSDate extend [
                    dk_isMonday [ ^ false ]
                ]

                """,
            ])
            commitAndTag(repo, "v1.1.0")
            // Greeting modified by hand.
            let greeting = (dir as NSString).appendingPathComponent("Packages/Greeting/Greeting.st")
            writeFile(greeting, ((try? String(contentsOfFile: greeting, encoding: .utf8)) ?? "") + "\"a local fix\"\n")
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            t.check(STalk.shared.interpreter.printString(ev(t, "DKCalendar version")) == "'1.0'", "DateKit 1.0.0 was loaded with the project")
            pw.window?.makeKeyAndOrderFront(nil)
            t.pump(0.1)
            let item = NSApp.mainMenu?.item(withTitle: "File")?.submenu?.item(withTitle: "Packages…")
            t.check(item != nil && (item?.target as? NSMenuItemValidation)?.validateMenuItem(item!) == true && STalkPackagesUI.frontProject() === pw,
                    "File ▸ Packages… is enabled for the front project")
            if let item, let target = item.target as? NSObject, let action = item.action { target.perform(action, with: item) }
            t.pump(0.3)
            guard let pk = NSApp.windows.compactMap({ $0.windowController as? PackagesWindowController }).first(where: { $0.root == dir }) else {
                t.fail("File ▸ Packages… did not open the Packages window"); pw.window?.close(); return
            }
            pk.showsErrorAlerts = false
            t.check(pk.window?.title == "Packages — " + (dir as NSString).lastPathComponent, "the window is titled after the project", pk.window?.title ?? "")
            let byName = Dictionary(uniqueKeysWithValues: pk.rows.map { ($0.name, $0) })
            t.check(byName["DateKit"]?.status == "ok" && byName["DateKit"]?.version == "1.0.0" && byName["DateKit"]?.source.hasPrefix("git file://") == true,
                    "DateKit: 1.0.0, git, ok", "\(pk.rows)")
            t.check(byName["Greeting"]?.status == "modified locally" && byName["Greeting"]?.source == "path vendor/Greeting",
                    "Greeting: path vendor/Greeting, modified locally", "\(pk.rows)")
            t.check(pk.select(package: "DateKit"), "a package can be selected")
            let d = pk.detailText
            t.check(d.contains("DateKit 1.0.0 — Calendar helpers") && d.contains("License: MIT") && d.contains("Classes: DKCalendar")
                    && d.contains("Extensions: NSDate (1 method: dk_isWeekend)") && d.contains("Depends on: nothing")
                    && d.contains("Required by: HelloPackages (the application)"), "the details: description, license, classes, extensions, dependencies", d)
            let b = pk.buttonStates
            t.check(b["Add…"] == true && b["Remove"] == true && b["Update"] == true && b["Update All"] == true && b["Check for Updates"] == true,
                    "Add…, Remove, Update, Update All and Check for Updates are enabled", "\(b)")
            t.check(b["Install"] == true, "Install is enabled while Packages/ differs from stalk.lock", "\(b)")
            t.snapshot(pk.window, "packages-window")
            // Check for Updates runs off the main thread.
            pk.startCheckForUpdates()
            t.check(pk.isCheckingForUpdates, "Check for Updates started")
            t.wait(30) { !pk.isCheckingForUpdates }
            t.check(pk.rows.first { $0.name == "DateKit" }?.status == "update available (1.1.0)", "DateKit: update available (1.1.0)", "\(pk.rows)")
            t.check(pk.message.contains("1 update available: DateKit 1.1.0"), "the result is shown under the buttons", pk.message)
            t.snapshot(pk.window, "packages-window-updates")
            // Update DateKit: the plan, then the new version runs without reopening; the dropped method is reported.
            pk.select(package: "DateKit")
            pk.run(.update(["DateKit"]))
            guard let plan = waitForPlan(t, pk) else { t.fail("no confirmation sheet: \(pk.message)"); pw.window?.close(); return }
            t.check(plan.lines.contains { $0.hasPrefix("  Update DateKit 1.0.0 → 1.1.0") }, "the sheet lists the update", "\(plan.lines)")
            t.check(plan.lines.contains("Classes that are replaced") && plan.lines.contains("  NSDate  (DateKit): 1 method — dk_isMonday"),
                    "and what the new version defines", "\(plan.lines)")
            t.snapshot(plan.window, "packages-plan-update")
            plan.clickApply()
            t.wait(10) { pk.operation == nil }
            t.check(STalk.shared.interpreter.printString(ev(t, "DKCalendar version")) == "'1.1'", "the update is loaded into the running program")
            t.check(STalk.shared.interpreter.printString(ev(t, "NSDate date dk_isMonday")) == "false", "with its new method")
            let dateKitFile = (dir as NSString).appendingPathComponent("Packages/DateKit/DateKit.st")
            t.check(pw.currentFile != dateKitFile || (pw.editor.string.contains("'1.1'") && !pw.isDirty), "the editor shows the new version of the open package file")
            t.check(pw.noticeText?.hasPrefix("Restart s-talk to finish updating DateKit: NSDate>>dk_isWeekend stays loaded") == true,
                    "the method the update dropped is reported in the project window", pw.noticeText ?? "no notice")
            t.check(pk.rows.first { $0.name == "DateKit" }?.status == "ok" && pk.rows.first { $0.name == "DateKit" }?.version == "1.1.0",
                    "DateKit 1.1.0, ok", "\(pk.rows)")
            t.snapshot(pw.window, "packages-update-notice")
            pk.window?.close()
            pw.window?.close()
        }
    }

    // MARK: Add from a folder

    static func shapesPackage(_ name: String = "Shapes") -> String {
        let src = pkgTempDir("src-" + name)
        writeTree(src, [
            "stalk.json": "{\n  \"description\": \"Squares\",\n  \"license\": \"BSD-2-Clause\",\n  \"name\": \"\(name)\",\n  \"version\": \"0.2.0\"\n}\n",
            "Shapes.st": """
            NSObject subclass: SHSquare [
                | side |
                side: n [ side := n ]
                area [ ^ side * side ]
            ]
            NSNumber extend [
                sh_squared [ ^ self * self ]
            ]

            """,
        ])
        return src
    }

    static func packagesAddFolder(_ t: STSelfTest) {
        withTemporaryCache("add") { _ in
            guard let dir = packagesExample(t) else { return }
            let src = shapesPackage()
            defer { try? FileManager.default.removeItem(atPath: src) }
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            let pk = PackagesWindowController.show(for: pw, select: nil)
            pk.showsErrorAlerts = false
            pk.showAddSheet()
            t.pump(0.3)
            guard let add = pk.addSheet else { t.fail("no Add… sheet"); return }
            t.snapshot(add.window, "packages-add-sheet")
            add.kind = .folder
            t.check(!add.canAdd, "Add is disabled without a location")
            add.setLocation(src)
            t.pump(0.1)
            t.check(add.canAdd && add.request?.location == src && add.request?.version == nil, "the sheet describes a folder source")
            t.snapshot(add.window, "packages-add-sheet-folder")
            add.clickAdd()
            guard let plan = waitForPlan(t, pk) else { t.fail("no confirmation sheet: \(pk.message)"); return }
            let lines = plan.lines
            t.check(lines.contains { $0.hasPrefix("  Add Shapes 0.2.0") } && lines.contains("New classes") && lines.contains("  SHSquare  (Shapes)"),
                    "the sheet lists the package and its new class", "\(lines)")
            t.check(lines.contains("  NSNumber  (Shapes): 1 method — sh_squared"), "and the extension of a Cocoa class", "\(lines)")
            t.check(plan.applyButton.isEnabled, "Apply is enabled")
            t.check(!FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("Packages/Shapes")), "nothing is written before Apply")
            t.snapshot(plan.window, "packages-plan")
            plan.clickApply()
            t.wait(10) { pk.operation == nil }
            t.check(STalk.shared.interpreter.printString(ev(t, "(SHSquare new side: 3) area")) == "9", "the new class is usable without reopening the project")
            t.check(STalk.shared.interpreter.printString(ev(t, "4 sh_squared")) == "16", "and the extension")
            t.check(pw.outlineLines.contains("  Shapes 0.2.0"), "the outline lists the package", "\(pw.outlineLines)")
            t.check(pk.rows.first { $0.name == "Shapes" }?.status == "ok", "the Packages window lists it as ok", "\(pk.rows)")
            t.check(pk.message == "Added Shapes 0.2.0. Loaded into the running program.", "the result line", pk.message)
            t.check(((try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)) ?? "").contains("\"Shapes\""),
                    "stalk.json names the package")
            t.check(pw.noticeText == nil, "no restart notice after an addition")
            pk.select(package: "Shapes")
            t.snapshot(pk.window, "packages-window-added")
            pk.window?.close()
            pw.window?.close()
        }
    }

    // MARK: collisions

    static func packagesCollision(_ t: STSelfTest) {
        withTemporaryCache("collision") { _ in
            guard let dir = packagesExample(t) else { return }
            writeFile((dir as NSString).appendingPathComponent("Helper.st"), "NSObject subclass: PKHelper [\n]\n")
            let src = pkgTempDir("src-clash")
            defer { try? FileManager.default.removeItem(atPath: src) }
            writeTree(src, [
                "stalk.json": "{\n  \"name\": \"Clash\",\n  \"version\": \"0.1.0\"\n}\n",
                "Clash.st": "\"Defines names that are taken.\"\n\nNSObject subclass: PKHelper [\n]\nNSString extend [\n    gr_shout [ ^ self ]\n]\n",
            ])
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            let pk = PackagesWindowController.show(for: pw, select: nil)
            pk.showsErrorAlerts = false
            pk.run(.add(STAddRequest(location: src)))
            guard let plan = waitForPlan(t, pk) else { t.fail("no confirmation sheet: \(pk.message)"); return }
            let lines = plan.lines
            t.check(!plan.plan.canApply && !plan.applyButton.isEnabled, "Apply is disabled while there are collisions")
            t.check(lines.first == "Name collisions — resolve these first", "the collisions come first", "\(lines)")
            t.check(lines.contains("  PKHelper is defined in two places:") && lines.contains("    Packages/Clash/Clash.st:3  (package Clash)")
                    && lines.contains("    Helper.st:1"), "a class collision lists both places", "\(lines)")
            t.check(lines.contains("  NSString>>gr_shout is defined in two places:") && lines.contains("    Packages/Greeting/Greeting.st:20  (package Greeting)")
                    && lines.contains("    Packages/Clash/Clash.st:6  (package Clash)"), "an extension collision lists both places", "\(lines)")
            t.snapshot(plan.window, "packages-plan-collision")
            // Both places open: the application's file in the project editor, the staged package file in a viewer.
            let rows = plan.rows
            if let i = rows.firstIndex(where: { $0.kind == .location && $0.text == "Helper.st:1" }) {
                plan.openLocation(row: i)
                t.pump(0.2)
                t.check(pw.currentFile == (dir as NSString).appendingPathComponent("Helper.st") && selectedText(pw.editor) == "PKHelper",
                        "clicking the application's place opens it in the project editor", "\(pw.currentFile ?? "") '\(selectedText(pw.editor))'")
            } else { t.fail("no row for Helper.st:1") }
            if let i = rows.firstIndex(where: { $0.kind == .location && $0.text.hasPrefix("Packages/Clash/Clash.st:3") }) {
                plan.openLocation(row: i)
                t.pump(0.2)
                let p = PackageFilePreview.last
                t.check(p?.window?.title == "Clash.st — Clash (not installed)" && p?.selectedText.contains("PKHelper") == true,
                        "clicking the place in the package that is not installed yet shows it", "\(p?.window?.title ?? "none") '\(p?.selectedText ?? "")'")
                if let w = p?.window { t.snapshot(w, "packages-collision-preview") }
                p?.window?.close()
            } else { t.fail("no row for Packages/Clash/Clash.st:3") }
            if let i = rows.firstIndex(where: { $0.kind == .location && $0.text.hasPrefix("Packages/Greeting/Greeting.st:20") }) {
                plan.openLocation(row: i)
                t.pump(0.2)
                t.check(pw.currentFile == (dir as NSString).appendingPathComponent("Packages/Greeting/Greeting.st") && selectedText(pw.editor) == "gr_shout",
                        "an installed package file opens in the project editor", "\(pw.currentFile ?? "") '\(selectedText(pw.editor))'")
            }
            let json = try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)
            plan.clickCancel()
            t.wait(5) { pk.operation == nil }
            t.check(pk.message == "Nothing was changed." && !FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("Packages/Clash"))
                    && json == (try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)),
                    "Cancel changes nothing", pk.message)
            pk.window?.close()
            pw.window?.close()
        }
    }

    /// A package that replaces methods of a Cocoa class (both sides): its own heading, clickable places, red subtitle,
    /// Apply disabled, nothing written.
    static func packagesCocoa(_ t: STSelfTest) {
        withTemporaryCache("cocoa") { _ in
            guard let dir = packagesExample(t) else { return }
            let src = pkgTempDir("src-rude")
            defer { try? FileManager.default.removeItem(atPath: src) }
            writeTree(src, [
                "stalk.json": "{\n  \"name\": \"Rude\",\n  \"version\": \"0.1.0\"\n}\n",
                "Rude.st": "\"Replaces methods NSString already has.\"\n\nNSString extend [\n    length [ ^ 0 ]\n]\nNSString class extend [\n    string [ ^ nil ]\n]\n",
            ])
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            let pk = PackagesWindowController.show(for: pw, select: nil)
            pk.showsErrorAlerts = false
            pk.run(.add(STAddRequest(location: src)))
            guard let plan = waitForPlan(t, pk) else { t.fail("no confirmation sheet: \(pk.message)"); return }
            let lines = plan.lines
            t.check(!plan.plan.canApply && !plan.applyButton.isEnabled, "Apply is disabled while a package replaces a Cocoa method")
            t.check(lines.first == "Methods of Cocoa classes that would be replaced — packages may not do that", "the replacements come first under their own heading", "\(lines)")
            t.check(lines.contains("  -[NSString length] would be replaced by:") && lines.contains("    Packages/Rude/Rude.st:4  (package Rude)")
                    && lines.contains("  +[NSString string] would be replaced by:") && lines.contains("    Packages/Rude/Rude.st:7  (package Rude)"),
                    "both sides are listed with their places", "\(lines)")
            t.check(!lines.contains("Name collisions — resolve these first"), "no collision heading")
            let subtitle = PackagePlanSheet.subtitle(plan.plan)
            t.check(subtitle == "These changes cannot be applied: a package would replace a method of a Cocoa class. Click a place to open it.",
                    "the red subtitle names the reason", subtitle)
            t.snapshot(plan.window, "packages-plan-cocoa")
            if let i = plan.rows.firstIndex(where: { $0.kind == .location && $0.text.hasPrefix("Packages/Rude/Rude.st:4") }) {
                plan.openLocation(row: i)
                t.pump(0.2)
                let p = PackageFilePreview.last
                t.check(p?.window?.title == "Rude.st — Rude (not installed)" && p?.selectedText.contains("length [ ^ 0 ]") == true,
                        "clicking the place shows the method in the package that is not installed", "\(p?.window?.title ?? "none") '\(p?.selectedText ?? "")'")
                p?.window?.close()
            } else { t.fail("no row for Packages/Rude/Rude.st:4") }
            let json = try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)
            plan.clickApply()
            t.pump(0.2)
            t.check(pk.operation?.planSheet != nil, "Apply does nothing while it is disabled")
            plan.clickCancel()
            t.wait(5) { pk.operation == nil }
            t.check(!FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("Packages/Rude"))
                    && json == (try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)),
                    "nothing was changed", pk.message)
            t.check(STalk.shared.interpreter.printString(ev(t, "'abc' length")) == "3", "-[NSString length] is untouched")
            pk.window?.close()
            pw.window?.close()
        }
    }

    // MARK: remove

    static func packagesRemove(_ t: STSelfTest) {
        withTemporaryCache("remove") { _ in
            guard let dir = packagesExample(t) else { return }
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            let pk = PackagesWindowController.show(for: pw, select: "Greeting")
            pk.showsErrorAlerts = false
            t.check(pk.selectedRow?.name == "Greeting" && pk.buttonStates["Remove"] == true, "Greeting is selected and can be removed")
            pk.run(.remove("Greeting"))
            guard let plan = waitForPlan(t, pk) else { t.fail("no confirmation sheet: \(pk.message)"); return }
            t.check(plan.lines.contains("  Remove Greeting 1.0.0") && plan.lines.contains("Removed (stays loaded until s-talk is restarted)")
                    && plan.lines.contains("  GRGreeter") && plan.lines.contains("  NSString>>gr_shout"), "the sheet lists what goes away", "\(plan.lines)")
            t.snapshot(plan.window, "packages-plan-remove")
            plan.clickApply()
            t.wait(10) { pk.operation == nil }
            t.check(!FileManager.default.fileExists(atPath: (dir as NSString).appendingPathComponent("Packages/Greeting")), "Packages/Greeting is gone")
            t.check(pw.noticeText == "Restart s-talk to finish removing Greeting: GRGreeter and NSString>>gr_shout stay loaded in the running program until then (classes cannot be unloaded).",
                    "the project window says what stays loaded", pw.noticeText ?? "no notice")
            t.check(!pw.outlineLines.contains("Packages"), "the outline has no Packages section any more", "\(pw.outlineLines)")
            t.check(pw.currentFile == (dir as NSString).appendingPathComponent("main.st") && pw.packageBannerText == nil,
                    "the editor no longer shows the removed file", pw.currentFile ?? "none")
            t.check(pk.rows.isEmpty && pk.detailText.contains("No packages."), "the Packages window is empty", "\(pk.rows)")
            t.snapshot(pw.window, "packages-remove-notice")
            t.snapshot(pk.window, "packages-window-empty")
            pk.window?.close()
            pw.window?.close()
        }
    }

    // MARK: cancel

    /// A fetcher whose first network step waits until the operation is cancelled.
    final class BlockingFetcher: STPackageFetching {
        let cancellation: STPackageCancellation
        init(_ c: STPackageCancellation) { cancellation = c }
        private func block() throws -> Never {
            while !cancellation.isCancelled { Thread.sleep(forTimeInterval: 0.02) }
            throw STPackageError("cancelled")
        }
        func gitVersions(_ url: String) throws -> [STGitVersion] { try block() }
        func fetchGit(_ url: String, ref: String, expectedCommit: String?) throws -> (directory: String, commit: String) { try block() }
        func fetchZip(_ location: String) throws -> (directory: String, archiveSha256: String) { try block() }
    }

    static func packagesCancel(_ t: STSelfTest) {
        withTemporaryCache("cancel") { _ in
            guard let dir = packagesExample(t) else { return }
            STalkPackagesUI.fetcherFactory = { BlockingFetcher($0) }
            defer { STalkPackagesUI.fetcherFactory = nil }
            let pw = STalk.shared.openProject(dir)
            t.pump(0.3)
            let pk = PackagesWindowController.show(for: pw, select: nil)
            pk.showsErrorAlerts = false
            let json = try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)
            pk.run(.add(STAddRequest(location: "https://example.invalid/never.git")))
            t.pump(0.4)
            guard let progress = pk.operation?.progressSheet else { t.fail("no progress sheet: \(pk.message)"); return }
            t.check(progress.title == "Adding a package…", "the progress sheet says what runs", progress.title)
            t.check(pk.buttonStates.values.allSatisfy { !$0 }, "the buttons are disabled meanwhile", "\(pk.buttonStates)")
            let v = ev(t, "3 + 4")
            t.check((v as? NSNumber)?.intValue == 7, "the interpreter stays usable on the main thread while fetching")
            t.snapshot(progress.window, "packages-progress")
            progress.clickCancel()
            t.check(t.wait(10) { pk.operation == nil }, "Cancel stops the fetch")
            t.check(pk.message == "Cancelled. Nothing was changed.", "the result line", pk.message)
            t.check(json == (try? String(contentsOfFile: (dir as NSString).appendingPathComponent("stalk.json"), encoding: .utf8)), "stalk.json is unchanged")
            let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: (dir as NSString).deletingLastPathComponent)) ?? [])
                .filter { $0.hasPrefix(".\((dir as NSString).lastPathComponent).stalk-pkg-") }
            t.check(leftovers.isEmpty, "no staging folder is left", "\(leftovers)")
            t.check(pk.buttonStates["Add…"] == true, "the window is usable again")
            pk.window?.close()
            pw.window?.close()
        }
    }

    // MARK: collision places in the error pane

    static func packagesErrorLinks(_ t: STSelfTest) {
        let dir = pkgTempDir("links")
        writeFile((dir as NSString).appendingPathComponent("C1.st"), "NSObject subclass: STLinkDup [\n]\n")
        writeFile((dir as NSString).appendingPathComponent("C2.st"), "\"second\"\nNSObject subclass: STLinkDup [\n]\n")
        writeFile((dir as NSString).appendingPathComponent("Other.st"), "NSObject subclass: STLinkOther [\n]\n")
        let pw = STalk.shared.openProject(dir)
        t.pump(0.3)
        let links = pw.output.locationLinks
        let c1 = (dir as NSString).appendingPathComponent("C1.st"), c2 = (dir as NSString).appendingPathComponent("C2.st")
        t.check(links.count >= 2 && links[links.count - 2].text == "C1.st:1" && links[links.count - 2].file == c1
                && links[links.count - 1].text == "C2.st:2" && links[links.count - 1].file == c2 && links[links.count - 1].line == 2,
                "both places of the collision are links in the error pane", "\(links)")
        pw.open(file: (dir as NSString).appendingPathComponent("Other.st"), select: nil)
        pw.output.clickLocationLink(links.count - 2)
        t.pump(0.2)
        t.check(pw.currentFile == c1 && selectedText(pw.editor) == "STLinkDup", "the first place opens", "\(pw.currentFile ?? "") '\(selectedText(pw.editor))'")
        pw.output.clickLocationLink(links.count - 1)
        t.pump(0.2)
        t.check(pw.currentFile == c2 && selectedText(pw.editor) == "STLinkDup" && pw.editor.selectedRange().location == (pw.editor.string as NSString).range(of: "STLinkDup").location,
                "the second place opens", "\(pw.currentFile ?? "") \(pw.editor.selectedRange())")
        t.snapshot(pw.window, "packages-error-links")
        pw.window?.close()
    }
}
